#ifndef CIFSAMPLER_H
#define CIFSAMPLER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NP_HISTORY_LEN 60
#define NP_MAX_IFNAME 32
#define NP_MAX_IP 64
#define NP_MAX_IFACES 64

typedef enum {
    NP_IFACE_AUTO_PHYSICAL = 0,
    NP_IFACE_ALL_NON_LOOPBACK = 1,
    NP_IFACE_SPECIFIC = 2
} np_iface_mode_t;

typedef struct {
    uint64_t rx_bps;
    uint64_t tx_bps;
    int64_t timestamp_ms;
} np_speed_point_t;

typedef struct {
    char name[NP_MAX_IFNAME];
    char ipv4[NP_MAX_IP];
    bool is_physical;
    bool is_up;
} np_iface_info_t;

typedef struct {
    uint64_t rx_bps;
    uint64_t tx_bps;
    uint64_t session_rx;
    uint64_t session_tx;
    uint64_t total_rx;
    uint64_t total_tx;
    uint64_t avg_rx_bps;
    uint64_t avg_tx_bps;
    uint64_t delta_rx;
    uint64_t delta_tx;
    char active_iface[NP_MAX_IFNAME];
    char active_ip[NP_MAX_IP];
    uint32_t history_count;
    np_speed_point_t history[NP_HISTORY_LEN];
} np_if_snapshot_t;

typedef struct np_if_sampler np_if_sampler_t;

/* Interface sampler */
np_if_sampler_t *np_if_sampler_create(void);
void np_if_sampler_destroy(np_if_sampler_t *sampler);
void np_if_sampler_set_mode(np_if_sampler_t *sampler, np_iface_mode_t mode, const char *specific_name);
void np_if_sampler_reset_baseline(np_if_sampler_t *sampler);
void np_if_sampler_tick(np_if_sampler_t *sampler, np_if_snapshot_t *out_snapshot);
uint32_t np_if_sampler_list_interfaces(np_iface_info_t *out_list, uint32_t max_count);
bool np_if_is_physical_name(const char *name);

#ifdef __cplusplus
}
#endif

#endif /* CIFSAMPLER_H */
