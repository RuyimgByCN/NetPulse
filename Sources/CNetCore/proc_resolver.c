#include "CNetCore.h"

#include <ctype.h>
#include <libproc.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc_info.h>

#define RESOLVE_CACHE_CAP 256
#define MAX_CUSTOM_TOKENS 32
#define MAX_TOKEN_LEN 48

typedef struct {
    bool occupied;
    int32_t pid;
    uint64_t start_sec;
    uint64_t start_usec;
    char app_key[NP_MAX_APP_KEY];
    char app_name[NP_MAX_APP_NAME];
    char bundle_path[NP_MAX_BUNDLE_PATH];
    bool is_proxy;
    bool is_system;
} resolve_cache_entry_t;

struct np_proc_resolver {
    pthread_mutex_t lock;
    resolve_cache_entry_t cache[RESOLVE_CACHE_CAP];
    char custom_tokens[MAX_CUSTOM_TOKENS][MAX_TOKEN_LEN];
    uint32_t custom_token_count;
    char ignored_tokens[MAX_CUSTOM_TOKENS][MAX_TOKEN_LEN];
    uint32_t ignored_token_count;
};

static const char *const kBuiltinProxyTokens[] = {
    "verge-mihomo",
    "clash",
    "mihomo",
    "surge",
    "sing-box",
    "v2ray",
    "xray",
    "stash",
    "shadowsocks",
    "ss-local",
    "trojan",
    "hysteria",
    "zerotier-one",
    "tailscaled",
    "wireguard",
    "openvpn",
    "proxifier",
    "nekoray",
    "v2rayu"
};

static bool contains_icase(const char *haystack, const char *needle) {
    if (!haystack || !needle || needle[0] == '\0') {
        return false;
    }
    size_t nlen = strlen(needle);
    size_t hlen = strlen(haystack);
    if (nlen > hlen) {
        return false;
    }
    for (size_t i = 0; i <= hlen - nlen; i++) {
        size_t j = 0;
        while (j < nlen) {
            unsigned char a = (unsigned char)haystack[i + j];
            unsigned char b = (unsigned char)needle[j];
            if (tolower(a) != tolower(b)) {
                break;
            }
            j++;
        }
        if (j == nlen) {
            return true;
        }
    }
    return false;
}

static const char *path_basename(const char *path) {
    if (!path) {
        return "";
    }
    const char *slash = strrchr(path, '/');
    return slash ? (slash + 1) : path;
}

static bool starts_with(const char *str, const char *prefix) {
    return strncmp(str, prefix, strlen(prefix)) == 0;
}

bool np_proc_extract_outermost_app(const char *exec_path, char *out_bundle, size_t cap) {
    if (!exec_path || !out_bundle || cap == 0) {
        return false;
    }
    out_bundle[0] = '\0';
    const char *match = strstr(exec_path, ".app/");
    size_t bundle_len = 0;
    if (match) {
        bundle_len = (size_t)((match + 4) - exec_path);
    } else {
        size_t len = strlen(exec_path);
        if (len > 4 && strcmp(exec_path + len - 4, ".app") == 0) {
            bundle_len = len;
        }
    }
    if (bundle_len == 0) {
        return false;
    }
    if (bundle_len >= cap) {
        bundle_len = cap - 1;
    }
    memcpy(out_bundle, exec_path, bundle_len);
    out_bundle[bundle_len] = '\0';
    return true;
}

static bool match_proxy_unlocked(const np_proc_resolver_t *resolver, const char *name) {
    if (!name || name[0] == '\0') {
        return false;
    }
    if (resolver) {
        for (uint32_t i = 0; i < resolver->ignored_token_count; i++) {
            if (contains_icase(name, resolver->ignored_tokens[i])) {
                return false;
            }
        }
    }
    size_t builtin_count = sizeof(kBuiltinProxyTokens) / sizeof(kBuiltinProxyTokens[0]);
    for (size_t i = 0; i < builtin_count; i++) {
        if (contains_icase(name, kBuiltinProxyTokens[i])) {
            return true;
        }
    }
    if (resolver) {
        for (uint32_t i = 0; i < resolver->custom_token_count; i++) {
            if (contains_icase(name, resolver->custom_tokens[i])) {
                return true;
            }
        }
    }
    return false;
}

np_proc_resolver_t *np_proc_resolver_create(void) {
    np_proc_resolver_t *resolver = (np_proc_resolver_t *)calloc(1, sizeof(np_proc_resolver_t));
    if (!resolver) {
        return NULL;
    }
    pthread_mutex_init(&resolver->lock, NULL);
    return resolver;
}

void np_proc_resolver_destroy(np_proc_resolver_t *resolver) {
    if (!resolver) {
        return;
    }
    pthread_mutex_destroy(&resolver->lock);
    free(resolver);
}

static uint32_t parse_csv_tokens(const char *tokens_csv, char out_tokens[][MAX_TOKEN_LEN], uint32_t max_tokens) {
    uint32_t count = 0;
    if (!tokens_csv || tokens_csv[0] == '\0') {
        return 0;
    }
    const char *p = tokens_csv;
    while (*p && count < max_tokens) {
        while (*p == ',' || *p == ';' || *p == '\n' || *p == '\r' || *p == ' ' || *p == '\t') {
            p++;
        }
        if (*p == '\0') {
            break;
        }
        const char *start = p;
        while (*p && *p != ',' && *p != ';' && *p != '\n' && *p != '\r') {
            p++;
        }
        const char *end = p;
        while (end > start && (end[-1] == ' ' || end[-1] == '\t')) {
            end--;
        }
        size_t len = (size_t)(end - start);
        if (len > 0) {
            if (len >= MAX_TOKEN_LEN) {
                len = MAX_TOKEN_LEN - 1;
            }
            memcpy(out_tokens[count], start, len);
            out_tokens[count][len] = '\0';
            count++;
        }
    }
    return count;
}

void np_proc_resolver_set_custom_proxies(np_proc_resolver_t *resolver, const char *tokens_csv) {
    if (!resolver) {
        return;
    }
    pthread_mutex_lock(&resolver->lock);
    resolver->custom_token_count = parse_csv_tokens(tokens_csv, resolver->custom_tokens, MAX_CUSTOM_TOKENS);
    /* Clear cache so updated proxy rules take effect immediately */
    memset(resolver->cache, 0, sizeof(resolver->cache));
    pthread_mutex_unlock(&resolver->lock);
}

void np_proc_resolver_set_ignored_proxies(np_proc_resolver_t *resolver, const char *tokens_csv) {
    if (!resolver) {
        return;
    }
    pthread_mutex_lock(&resolver->lock);
    resolver->ignored_token_count = parse_csv_tokens(tokens_csv, resolver->ignored_tokens, MAX_CUSTOM_TOKENS);
    memset(resolver->cache, 0, sizeof(resolver->cache));
    pthread_mutex_unlock(&resolver->lock);
}

bool np_proc_is_proxy_name(np_proc_resolver_t *resolver, const char *name) {
    if (!name || name[0] == '\0') {
        return false;
    }
    if (!resolver) {
        return match_proxy_unlocked(NULL, name);
    }
    pthread_mutex_lock(&resolver->lock);
    bool matched = match_proxy_unlocked(resolver, name);
    pthread_mutex_unlock(&resolver->lock);
    return matched;
}

static bool is_system_binary_or_bundle(const char *exec_path, const char *bundle_path) {
    if (bundle_path && bundle_path[0] != '\0') {
        if (starts_with(bundle_path, "/System/Library/")) {
            return true;
        }
        return false;
    }
    if (!exec_path || exec_path[0] == '\0') {
        return true;
    }
    if (starts_with(exec_path, "/System/") ||
        starts_with(exec_path, "/usr/") ||
        starts_with(exec_path, "/sbin/") ||
        starts_with(exec_path, "/bin/") ||
        starts_with(exec_path, "/Library/Apple/")) {
        return true;
    }
    return true;
}

static void derive_app_name_from_bundle(const char *bundle_path, char *out_name, size_t cap) {
    const char *base = path_basename(bundle_path);
    strlcpy(out_name, base, cap);
    size_t len = strlen(out_name);
    if (len > 4 && strcmp(out_name + len - 4, ".app") == 0) {
        out_name[len - 4] = '\0';
    }
}

void np_proc_resolver_resolve(
    np_proc_resolver_t *resolver,
    int32_t pid,
    const char *fallback_name,
    char *out_app_key,
    size_t key_cap,
    char *out_app_name,
    size_t name_cap,
    char *out_bundle_path,
    size_t bundle_cap,
    bool *out_is_proxy,
    bool *out_is_system
) {
    if (!out_app_key || !out_app_name || !out_bundle_path || !out_is_proxy || !out_is_system) {
        return;
    }
    out_app_key[0] = '\0';
    out_app_name[0] = '\0';
    out_bundle_path[0] = '\0';
    *out_is_proxy = false;
    *out_is_system = false;

    const char *safe_fallback = (fallback_name && fallback_name[0] != '\0') ? fallback_name : "unknown";

    struct proc_bsdinfo bsd_info;
    bool has_bsd = false;
    if (pid > 0 && proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd_info, (int)sizeof(bsd_info)) == (int)sizeof(bsd_info)) {
        has_bsd = true;
    }

    uint32_t slot = (uint32_t)pid % RESOLVE_CACHE_CAP;
    if (resolver && has_bsd && pid > 0) {
        pthread_mutex_lock(&resolver->lock);
        resolve_cache_entry_t *ce = &resolver->cache[slot];
        if (ce->occupied &&
            ce->pid == pid &&
            ce->start_sec == bsd_info.pbi_start_tvsec &&
            ce->start_usec == bsd_info.pbi_start_tvusec) {
            strlcpy(out_app_key, ce->app_key, key_cap);
            strlcpy(out_app_name, ce->app_name, name_cap);
            strlcpy(out_bundle_path, ce->bundle_path, bundle_cap);
            *out_is_proxy = ce->is_proxy;
            *out_is_system = ce->is_system;
            pthread_mutex_unlock(&resolver->lock);
            return;
        }
        pthread_mutex_unlock(&resolver->lock);
    }

    char exec_path[PROC_PIDPATHINFO_MAXSIZE];
    exec_path[0] = '\0';
    int path_ret = (pid > 0) ? proc_pidpath(pid, exec_path, sizeof(exec_path)) : 0;

    char bundle_path[NP_MAX_BUNDLE_PATH];
    bundle_path[0] = '\0';
    bool has_bundle = false;

    if (path_ret > 0) {
        has_bundle = np_proc_extract_outermost_app(exec_path, bundle_path, sizeof(bundle_path));
    }

    const char *exec_base = (path_ret > 0) ? path_basename(exec_path) : safe_fallback;

    /* Determine proxy status early on the process itself */
    bool is_proxy = false;
    if (resolver) {
        pthread_mutex_lock(&resolver->lock);
        is_proxy = match_proxy_unlocked(resolver, exec_base) || match_proxy_unlocked(resolver, safe_fallback);
        pthread_mutex_unlock(&resolver->lock);
    } else {
        is_proxy = match_proxy_unlocked(NULL, exec_base) || match_proxy_unlocked(NULL, safe_fallback);
    }

    /* Check ancestor up to 3 hops if not in a .app bundle and not a system/proxy daemon */
    if (!has_bundle && !is_proxy && has_bsd && path_ret > 0 &&
        !starts_with(exec_path, "/System/") && !starts_with(exec_path, "/usr/") &&
        !starts_with(exec_path, "/sbin/") && !starts_with(exec_path, "/bin/")) {
        int32_t cur_ppid = (int32_t)bsd_info.pbi_ppid;
        for (int hop = 0; hop < 3 && cur_ppid > 1; hop++) {
            char p_path[PROC_PIDPATHINFO_MAXSIZE];
            p_path[0] = '\0';
            if (proc_pidpath(cur_ppid, p_path, sizeof(p_path)) > 0) {
                if (np_proc_extract_outermost_app(p_path, bundle_path, sizeof(bundle_path))) {
                    has_bundle = true;
                    break;
                }
            }
            struct proc_bsdinfo p_info;
            if (proc_pidinfo(cur_ppid, PROC_PIDTBSDINFO, 0, &p_info, (int)sizeof(p_info)) != (int)sizeof(p_info)) {
                break;
            }
            cur_ppid = (int32_t)p_info.pbi_ppid;
        }
    }

    char app_key[NP_MAX_APP_KEY];
    char app_name[NP_MAX_APP_NAME];
    if (has_bundle) {
        strlcpy(app_key, bundle_path, sizeof(app_key));
        derive_app_name_from_bundle(bundle_path, app_name, sizeof(app_name));
    } else if (path_ret > 0) {
        strlcpy(app_key, exec_path, sizeof(app_key));
        strlcpy(app_name, exec_base, sizeof(app_name));
    } else {
        strlcpy(app_key, safe_fallback, sizeof(app_key));
        strlcpy(app_name, safe_fallback, sizeof(app_name));
    }

    if (!is_proxy) {
        if (resolver) {
            pthread_mutex_lock(&resolver->lock);
            is_proxy = match_proxy_unlocked(resolver, app_name);
            pthread_mutex_unlock(&resolver->lock);
        } else {
            is_proxy = match_proxy_unlocked(NULL, app_name);
        }
    }

    bool is_system = !is_proxy && is_system_binary_or_bundle(path_ret > 0 ? exec_path : NULL, has_bundle ? bundle_path : NULL);

    strlcpy(out_app_key, app_key, key_cap);
    strlcpy(out_app_name, app_name, name_cap);
    strlcpy(out_bundle_path, has_bundle ? bundle_path : "", bundle_cap);
    *out_is_proxy = is_proxy;
    *out_is_system = is_system;

    if (resolver && has_bsd && pid > 0) {
        pthread_mutex_lock(&resolver->lock);
        resolve_cache_entry_t *ce = &resolver->cache[slot];
        ce->occupied = true;
        ce->pid = pid;
        ce->start_sec = bsd_info.pbi_start_tvsec;
        ce->start_usec = bsd_info.pbi_start_tvusec;
        strlcpy(ce->app_key, out_app_key, sizeof(ce->app_key));
        strlcpy(ce->app_name, out_app_name, sizeof(ce->app_name));
        strlcpy(ce->bundle_path, out_bundle_path, sizeof(ce->bundle_path));
        ce->is_proxy = is_proxy;
        ce->is_system = is_system;
        pthread_mutex_unlock(&resolver->lock);
    }
}
