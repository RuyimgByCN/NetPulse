#ifndef CNETCORE_H
#define CNETCORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NP_HISTORY_LEN 60
#define NP_MAX_IFNAME 32
#define NP_MAX_IP 64
#define NP_MAX_APP_KEY 256
#define NP_MAX_APP_NAME 64
#define NP_MAX_BUNDLE_PATH 256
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

typedef struct {
    char app_key[NP_MAX_APP_KEY];
    char app_name[NP_MAX_APP_NAME];
    char bundle_path[NP_MAX_BUNDLE_PATH];
    uint64_t rx_bps;
    uint64_t tx_bps;
    uint64_t total_rx;
    uint64_t total_tx;
    bool is_proxy;
    bool is_system;
    uint32_t proc_count;
} np_app_traffic_t;

typedef struct {
    int64_t bucket_ts;
    uint64_t bytes_in;
    uint64_t bytes_out;
} np_time_bucket_t;

typedef struct np_if_sampler np_if_sampler_t;
typedef struct np_proc_resolver np_proc_resolver_t;
typedef struct np_nettop_engine np_nettop_engine_t;
typedef struct np_traffic_db np_traffic_db_t;

/* Interface sampler */
np_if_sampler_t *np_if_sampler_create(void);
void np_if_sampler_destroy(np_if_sampler_t *sampler);
void np_if_sampler_set_mode(np_if_sampler_t *sampler, np_iface_mode_t mode, const char *specific_name);
void np_if_sampler_reset_baseline(np_if_sampler_t *sampler);
void np_if_sampler_tick(np_if_sampler_t *sampler, np_if_snapshot_t *out_snapshot);
uint32_t np_if_sampler_list_interfaces(np_iface_info_t *out_list, uint32_t max_count);
bool np_if_is_physical_name(const char *name);

/* Process resolver */
np_proc_resolver_t *np_proc_resolver_create(void);
void np_proc_resolver_destroy(np_proc_resolver_t *resolver);
void np_proc_resolver_set_custom_proxies(np_proc_resolver_t *resolver, const char *tokens_csv);
void np_proc_resolver_set_ignored_proxies(np_proc_resolver_t *resolver, const char *tokens_csv);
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
);
bool np_proc_is_proxy_name(np_proc_resolver_t *resolver, const char *name);
bool np_proc_extract_outermost_app(const char *exec_path, char *out_bundle, size_t cap);

/* Traffic DB */
np_traffic_db_t *np_db_open(const char *db_path);
void np_db_close(np_traffic_db_t *db);
void np_db_record_delta(
    np_traffic_db_t *db,
    int64_t unix_sec,
    const char *app_key,
    const char *app_name,
    const char *bundle_path,
    bool is_proxy,
    bool is_system,
    uint64_t bytes_in,
    uint64_t bytes_out
);
bool np_db_flush(np_traffic_db_t *db);
uint32_t np_db_query_apps(
    np_traffic_db_t *db,
    int64_t start_ts,
    int64_t end_ts,
    bool exclude_proxy,
    np_app_traffic_t *out_apps,
    uint32_t max_count
);
uint32_t np_db_query_buckets(
    np_traffic_db_t *db,
    int64_t start_ts,
    int64_t end_ts,
    int64_t bucket_sec,
    bool exclude_proxy,
    np_time_bucket_t *out_buckets,
    uint32_t max_count
);
void np_db_record_iface_delta(
    np_traffic_db_t *db,
    int64_t unix_sec,
    uint64_t bytes_in,
    uint64_t bytes_out
);
uint32_t np_db_query_iface_buckets(
    np_traffic_db_t *db,
    int64_t start_ts,
    int64_t end_ts,
    int64_t bucket_sec,
    np_time_bucket_t *out_buckets,
    uint32_t max_count
);
bool np_db_prune_older_than(np_traffic_db_t *db, int64_t cutoff_ts);
bool np_db_clear_all(np_traffic_db_t *db);

/* Nettop pipe engine */
np_nettop_engine_t *np_nettop_create(np_proc_resolver_t *resolver, np_traffic_db_t *db);
void np_nettop_destroy(np_nettop_engine_t *engine);
bool np_nettop_start(np_nettop_engine_t *engine, uint32_t interval_sec);
void np_nettop_stop(np_nettop_engine_t *engine);
void np_nettop_set_interval(np_nettop_engine_t *engine, uint32_t interval_sec);
void np_nettop_pause(np_nettop_engine_t *engine);
void np_nettop_resume(np_nettop_engine_t *engine);
uint32_t np_nettop_get_snapshot(np_nettop_engine_t *engine, np_app_traffic_t *out_apps, uint32_t max_count);
int np_nettop_parse_csv_line(
    const char *line,
    size_t len,
    char *out_name,
    size_t name_cap,
    int32_t *out_pid,
    uint64_t *out_in,
    uint64_t *out_out
);

#ifdef __cplusplus
}
#endif

#endif /* CNETCORE_H */
