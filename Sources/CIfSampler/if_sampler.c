#include "CIfSampler.h"

#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <time.h>

#define RT_ROUNDUP(a) ((a) > 0 ? (1 + (((a) - 1) | (sizeof(uint32_t) - 1))) : sizeof(uint32_t))

typedef struct {
    char name[NP_MAX_IFNAME];
    uint64_t prev_rx;
    uint64_t prev_tx;
    bool has_prev;
    bool seen_this_tick;
} np_if_counter_t;

struct np_if_sampler {
    np_iface_mode_t mode;
    char specific_name[NP_MAX_IFNAME];

    np_if_counter_t counters[NP_MAX_IFACES];
    uint32_t counter_count;

    uint8_t *sysctl_buf;
    size_t sysctl_cap;

    uint64_t last_ns;
    bool has_baseline;
    uint32_t tick_count;

    uint64_t session_rx;
    uint64_t session_tx;
    char active_iface[NP_MAX_IFNAME];
    char active_ip[NP_MAX_IP];

    np_speed_point_t history[NP_HISTORY_LEN];
    uint32_t history_head;
    uint32_t history_count;
};

static bool starts_with(const char *str, const char *prefix) {
    size_t plen = strlen(prefix);
    return strncmp(str, prefix, plen) == 0;
}

bool np_if_is_physical_name(const char *name) {
    if (!name || name[0] == '\0') {
        return false;
    }
    static const char *const excluded_prefixes[] = {
        "lo", "utun", "feth", "awdl", "llw", "bridge",
        "gif", "stf", "ipsec", "anpi", "ap", "XHC", "pktap", "vmenet"
    };
    size_t count = sizeof(excluded_prefixes) / sizeof(excluded_prefixes[0]);
    for (size_t i = 0; i < count; i++) {
        if (starts_with(name, excluded_prefixes[i])) {
            return false;
        }
    }
    return true;
}

static bool should_include_iface(const np_if_sampler_t *sampler, const char *name, int flags) {
    if ((flags & (IFF_UP | IFF_RUNNING)) != (IFF_UP | IFF_RUNNING)) {
        return false;
    }
    if (flags & IFF_LOOPBACK) {
        return false;
    }
    switch (sampler->mode) {
        case NP_IFACE_AUTO_PHYSICAL:
            return np_if_is_physical_name(name);
        case NP_IFACE_ALL_NON_LOOPBACK:
            return !starts_with(name, "lo");
        case NP_IFACE_SPECIFIC:
            return sampler->specific_name[0] != '\0' && strcmp(name, sampler->specific_name) == 0;
    }
    return false;
}

static np_if_counter_t *find_or_add_counter(np_if_sampler_t *sampler, const char *name) {
    for (uint32_t i = 0; i < sampler->counter_count; i++) {
        if (strcmp(sampler->counters[i].name, name) == 0) {
            return &sampler->counters[i];
        }
    }
    if (sampler->counter_count >= NP_MAX_IFACES) {
        return NULL;
    }
    np_if_counter_t *entry = &sampler->counters[sampler->counter_count++];
    memset(entry, 0, sizeof(*entry));
    strlcpy(entry->name, name, sizeof(entry->name));
    return entry;
}

static void extract_ifname_from_ifm2(const struct if_msghdr2 *ifm, char *out_name, size_t cap) {
    out_name[0] = '\0';
    if (!(ifm->ifm_addrs & RTA_IFP)) {
        return;
    }
    const uint8_t *ptr = (const uint8_t *)(ifm + 1);
    const uint8_t *end = (const uint8_t *)ifm + ifm->ifm_msglen;

    for (int bit = 1; bit <= RTA_IFP && ptr < end; bit <<= 1) {
        if (!(ifm->ifm_addrs & bit)) {
            continue;
        }
        const struct sockaddr *sa = (const struct sockaddr *)ptr;
        if ((size_t)(end - ptr) < sizeof(struct sockaddr)) {
            break;
        }
        if (bit == RTA_IFP) {
            if (sa->sa_family == AF_LINK) {
                const struct sockaddr_dl *sdl = (const struct sockaddr_dl *)sa;
                if (sdl->sdl_nlen > 0 && (const uint8_t *)sdl->sdl_data + sdl->sdl_nlen <= end) {
                    size_t copy_len = sdl->sdl_nlen < cap - 1 ? sdl->sdl_nlen : cap - 1;
                    memcpy(out_name, sdl->sdl_data, copy_len);
                    out_name[copy_len] = '\0';
                }
            }
            break;
        }
        ptr += RT_ROUNDUP(sa->sa_len);
    }
}

static void lookup_ipv4_for_iface(const char *ifname, char *out_ip, size_t cap) {
    out_ip[0] = '\0';
    if (!ifname || ifname[0] == '\0') {
        return;
    }
    struct ifaddrs *ifap = NULL;
    if (getifaddrs(&ifap) != 0 || !ifap) {
        return;
    }
    for (struct ifaddrs *ifa = ifap; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr || !ifa->ifa_name) {
            continue;
        }
        if (ifa->ifa_addr->sa_family == AF_INET && strcmp(ifa->ifa_name, ifname) == 0) {
            const struct sockaddr_in *sin = (const struct sockaddr_in *)ifa->ifa_addr;
            inet_ntop(AF_INET, &sin->sin_addr, out_ip, (socklen_t)cap);
            break;
        }
    }
    freeifaddrs(ifap);
}

static int64_t current_wall_ms(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (int64_t)tv.tv_sec * 1000LL + (int64_t)(tv.tv_usec / 1000);
}

np_if_sampler_t *np_if_sampler_create(void) {
    np_if_sampler_t *sampler = (np_if_sampler_t *)calloc(1, sizeof(np_if_sampler_t));
    if (!sampler) {
        return NULL;
    }
    sampler->mode = NP_IFACE_AUTO_PHYSICAL;
    sampler->sysctl_cap = 8192;
    sampler->sysctl_buf = (uint8_t *)malloc(sampler->sysctl_cap);
    if (!sampler->sysctl_buf) {
        free(sampler);
        return NULL;
    }
    return sampler;
}

void np_if_sampler_destroy(np_if_sampler_t *sampler) {
    if (!sampler) {
        return;
    }
    free(sampler->sysctl_buf);
    free(sampler);
}

void np_if_sampler_set_mode(np_if_sampler_t *sampler, np_iface_mode_t mode, const char *specific_name) {
    if (!sampler) {
        return;
    }
    sampler->mode = mode;
    if (specific_name) {
        strlcpy(sampler->specific_name, specific_name, sizeof(sampler->specific_name));
    } else {
        sampler->specific_name[0] = '\0';
    }
    np_if_sampler_reset_baseline(sampler);
}

void np_if_sampler_reset_baseline(np_if_sampler_t *sampler) {
    if (!sampler) {
        return;
    }
    sampler->has_baseline = false;
    sampler->last_ns = 0;
    for (uint32_t i = 0; i < sampler->counter_count; i++) {
        sampler->counters[i].has_prev = false;
    }
}

static bool read_iflist2(np_if_sampler_t *sampler, size_t *out_len) {
    int mib[6] = {CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0};
    size_t needed = 0;
    if (sysctl(mib, 6, NULL, &needed, NULL, 0) != 0 || needed == 0) {
        return false;
    }
    if (needed > sampler->sysctl_cap) {
        size_t new_cap = needed + 4096;
        uint8_t *new_buf = (uint8_t *)realloc(sampler->sysctl_buf, new_cap);
        if (!new_buf) {
            return false;
        }
        sampler->sysctl_buf = new_buf;
        sampler->sysctl_cap = new_cap;
    }
    size_t actual = sampler->sysctl_cap;
    if (sysctl(mib, 6, sampler->sysctl_buf, &actual, NULL, 0) != 0) {
        return false;
    }
    *out_len = actual;
    return true;
}

void np_if_sampler_tick(np_if_sampler_t *sampler, np_if_snapshot_t *out_snapshot) {
    if (!sampler || !out_snapshot) {
        return;
    }
    memset(out_snapshot, 0, sizeof(*out_snapshot));

    uint64_t now_ns = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    double dt_sec = 0.0;
    bool valid_dt = false;
    if (sampler->has_baseline && now_ns > sampler->last_ns) {
        dt_sec = (double)(now_ns - sampler->last_ns) / 1e9;
        if (dt_sec >= 0.1 && dt_sec <= 10.0) {
            valid_dt = true;
        }
    }

    size_t buf_len = 0;
    if (!read_iflist2(sampler, &buf_len)) {
        return;
    }

    for (uint32_t i = 0; i < sampler->counter_count; i++) {
        sampler->counters[i].seen_this_tick = false;
    }

    uint64_t total_delta_rx = 0;
    uint64_t total_delta_tx = 0;
    uint64_t total_iface_rx = 0;
    uint64_t total_iface_tx = 0;
    uint64_t best_iface_delta = 0;
    char best_iface[NP_MAX_IFNAME] = {0};
    char first_candidate[NP_MAX_IFNAME] = {0};

    const uint8_t *cur = sampler->sysctl_buf;
    const uint8_t *end = sampler->sysctl_buf + buf_len;

    while (cur + sizeof(struct if_msghdr) <= end) {
        const struct if_msghdr *hdr = (const struct if_msghdr *)cur;
        if (hdr->ifm_msglen == 0 || cur + hdr->ifm_msglen > end) {
            break;
        }
        if (hdr->ifm_type == RTM_IFINFO2 && hdr->ifm_msglen >= sizeof(struct if_msghdr2)) {
            const struct if_msghdr2 *ifm2 = (const struct if_msghdr2 *)cur;
            char ifname[NP_MAX_IFNAME];
            extract_ifname_from_ifm2(ifm2, ifname, sizeof(ifname));

            if (ifname[0] != '\0' && should_include_iface(sampler, ifname, ifm2->ifm_flags)) {
                if (first_candidate[0] == '\0') {
                    strlcpy(first_candidate, ifname, sizeof(first_candidate));
                }
                uint64_t rx = ifm2->ifm_data.ifi_ibytes;
                uint64_t tx = ifm2->ifm_data.ifi_obytes;
                total_iface_rx += rx;
                total_iface_tx += tx;
                np_if_counter_t *ctr = find_or_add_counter(sampler, ifname);
                if (ctr) {
                    ctr->seen_this_tick = true;
                    if (valid_dt && ctr->has_prev && rx >= ctr->prev_rx && tx >= ctr->prev_tx) {
                        uint64_t drx = rx - ctr->prev_rx;
                        uint64_t dtx = tx - ctr->prev_tx;
                        total_delta_rx += drx;
                        total_delta_tx += dtx;
                        uint64_t sum = drx + dtx;
                        if (sum > best_iface_delta) {
                            best_iface_delta = sum;
                            strlcpy(best_iface, ifname, sizeof(best_iface));
                        }
                    }
                    ctr->prev_rx = rx;
                    ctr->prev_tx = tx;
                    ctr->has_prev = true;
                }
            }
        }
        cur += hdr->ifm_msglen;
    }

    for (uint32_t i = 0; i < sampler->counter_count; i++) {
        if (!sampler->counters[i].seen_this_tick) {
            sampler->counters[i].has_prev = false;
        }
    }

    sampler->last_ns = now_ns;
    sampler->has_baseline = true;
    sampler->tick_count++;

    uint64_t rx_bps = 0;
    uint64_t tx_bps = 0;
    if (valid_dt) {
        rx_bps = (uint64_t)((double)total_delta_rx / dt_sec);
        tx_bps = (uint64_t)((double)total_delta_tx / dt_sec);
        sampler->session_rx += total_delta_rx;
        sampler->session_tx += total_delta_tx;
    }

    const char *chosen_iface = best_iface[0] != '\0' ? best_iface :
        (sampler->active_iface[0] != '\0' ? sampler->active_iface : first_candidate);

    if (chosen_iface[0] != '\0') {
        bool changed = strcmp(sampler->active_iface, chosen_iface) != 0;
        if (changed) {
            strlcpy(sampler->active_iface, chosen_iface, sizeof(sampler->active_iface));
        }
        if (changed || (sampler->tick_count % 15 == 1) || sampler->active_ip[0] == '\0') {
            lookup_ipv4_for_iface(sampler->active_iface, sampler->active_ip, sizeof(sampler->active_ip));
        }
    }

    sampler->history[sampler->history_head].rx_bps = rx_bps;
    sampler->history[sampler->history_head].tx_bps = tx_bps;
    sampler->history[sampler->history_head].timestamp_ms = current_wall_ms();
    sampler->history_head = (sampler->history_head + 1) % NP_HISTORY_LEN;
    if (sampler->history_count < NP_HISTORY_LEN) {
        sampler->history_count++;
    }

    out_snapshot->rx_bps = rx_bps;
    out_snapshot->tx_bps = tx_bps;
    out_snapshot->session_rx = sampler->session_rx;
    out_snapshot->session_tx = sampler->session_tx;
    out_snapshot->total_rx = total_iface_rx;
    out_snapshot->total_tx = total_iface_tx;
    out_snapshot->delta_rx = valid_dt ? total_delta_rx : 0;
    out_snapshot->delta_tx = valid_dt ? total_delta_tx : 0;
    strlcpy(out_snapshot->active_iface, sampler->active_iface, sizeof(out_snapshot->active_iface));
    strlcpy(out_snapshot->active_ip, sampler->active_ip, sizeof(out_snapshot->active_ip));
    out_snapshot->history_count = sampler->history_count;

    uint64_t sum_rx_bps = 0;
    uint64_t sum_tx_bps = 0;
    uint32_t start = (sampler->history_count == NP_HISTORY_LEN) ? sampler->history_head : 0;
    for (uint32_t i = 0; i < sampler->history_count; i++) {
        uint32_t idx = (start + i) % NP_HISTORY_LEN;
        out_snapshot->history[i] = sampler->history[idx];
        sum_rx_bps += sampler->history[idx].rx_bps;
        sum_tx_bps += sampler->history[idx].tx_bps;
    }
    if (sampler->history_count > 0) {
        out_snapshot->avg_rx_bps = sum_rx_bps / sampler->history_count;
        out_snapshot->avg_tx_bps = sum_tx_bps / sampler->history_count;
    }
}

uint32_t np_if_sampler_list_interfaces(np_iface_info_t *out_list, uint32_t max_count) {
    if (!out_list || max_count == 0) {
        return 0;
    }
    struct ifaddrs *ifap = NULL;
    if (getifaddrs(&ifap) != 0 || !ifap) {
        return 0;
    }

    uint32_t count = 0;
    for (struct ifaddrs *ifa = ifap; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_name || (ifa->ifa_flags & IFF_LOOPBACK)) {
            continue;
        }
        int32_t found = -1;
        for (uint32_t i = 0; i < count; i++) {
            if (strcmp(out_list[i].name, ifa->ifa_name) == 0) {
                found = (int32_t)i;
                break;
            }
        }
        if (found < 0) {
            if (count >= max_count) {
                continue;
            }
            found = (int32_t)count++;
            memset(&out_list[found], 0, sizeof(np_iface_info_t));
            strlcpy(out_list[found].name, ifa->ifa_name, sizeof(out_list[found].name));
            out_list[found].is_physical = np_if_is_physical_name(ifa->ifa_name);
            out_list[found].is_up = (ifa->ifa_flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING);
        }
        if (ifa->ifa_addr && ifa->ifa_addr->sa_family == AF_INET && out_list[found].ipv4[0] == '\0') {
            const struct sockaddr_in *sin = (const struct sockaddr_in *)ifa->ifa_addr;
            inet_ntop(AF_INET, &sin->sin_addr, out_list[found].ipv4, sizeof(out_list[found].ipv4));
        }
    }

    freeifaddrs(ifap);
    return count;
}
