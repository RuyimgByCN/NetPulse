#include "CNetCore.h"

#include <pthread.h>
#include <sqlite3.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    int64_t hour_ts;
    char app_key[NP_MAX_APP_KEY];
    char app_name[NP_MAX_APP_NAME];
    char bundle_path[NP_MAX_BUNDLE_PATH];
    bool is_proxy;
    bool is_system;
    uint64_t bytes_in;
    uint64_t bytes_out;
} dirty_entry_t;

typedef struct {
    int64_t hour_ts;
    uint64_t bytes_in;
    uint64_t bytes_out;
} dirty_iface_entry_t;

struct np_traffic_db {
    sqlite3 *conn;
    pthread_mutex_t dirty_lock;
    pthread_mutex_t db_lock;
    dirty_entry_t *dirty;
    uint32_t dirty_count;
    uint32_t dirty_cap;
    dirty_iface_entry_t *iface_dirty;
    uint32_t iface_dirty_count;
    uint32_t iface_dirty_cap;
};

static const char *kSchemaSQL =
    "PRAGMA journal_mode=WAL;"
    "PRAGMA synchronous=NORMAL;"
    "PRAGMA temp_store=MEMORY;"
    "PRAGMA cache_size=-128;"
    "PRAGMA mmap_size=0;"
    "CREATE TABLE IF NOT EXISTS traffic_hourly ("
    "  hour_ts INTEGER NOT NULL,"
    "  app_key TEXT NOT NULL,"
    "  app_name TEXT NOT NULL,"
    "  bundle_path TEXT NOT NULL,"
    "  is_proxy INTEGER NOT NULL DEFAULT 0,"
    "  is_system INTEGER NOT NULL DEFAULT 0,"
    "  bytes_in INTEGER NOT NULL DEFAULT 0,"
    "  bytes_out INTEGER NOT NULL DEFAULT 0,"
    "  PRIMARY KEY (hour_ts, app_key)"
    ");"
    "CREATE INDEX IF NOT EXISTS idx_traffic_hourly_ts ON traffic_hourly(hour_ts);"
    "CREATE TABLE IF NOT EXISTS interface_hourly ("
    "  hour_ts INTEGER PRIMARY KEY,"
    "  bytes_in INTEGER NOT NULL DEFAULT 0,"
    "  bytes_out INTEGER NOT NULL DEFAULT 0"
    ");";

np_traffic_db_t *np_db_open(const char *db_path) {
    if (!db_path || db_path[0] == '\0') {
        return NULL;
    }
    np_traffic_db_t *db = (np_traffic_db_t *)calloc(1, sizeof(np_traffic_db_t));
    if (!db) {
        return NULL;
    }
    pthread_mutex_init(&db->dirty_lock, NULL);
    pthread_mutex_init(&db->db_lock, NULL);

    int flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX;
    if (sqlite3_open_v2(db_path, &db->conn, flags, NULL) != SQLITE_OK) {
        if (db->conn) {
            sqlite3_close(db->conn);
        }
        pthread_mutex_destroy(&db->dirty_lock);
        pthread_mutex_destroy(&db->db_lock);
        free(db);
        return NULL;
    }

    sqlite3_busy_timeout(db->conn, 3000);
    char *err = NULL;
    if (sqlite3_exec(db->conn, kSchemaSQL, NULL, NULL, &err) != SQLITE_OK) {
        if (err) {
            sqlite3_free(err);
        }
        sqlite3_close(db->conn);
        pthread_mutex_destroy(&db->dirty_lock);
        pthread_mutex_destroy(&db->db_lock);
        free(db);
        return NULL;
    }
    return db;
}

void np_db_close(np_traffic_db_t *db) {
    if (!db) {
        return;
    }
    np_db_flush(db);
    pthread_mutex_lock(&db->db_lock);
    if (db->conn) {
        sqlite3_close(db->conn);
        db->conn = NULL;
    }
    pthread_mutex_unlock(&db->db_lock);

    pthread_mutex_lock(&db->dirty_lock);
    free(db->dirty);
    db->dirty = NULL;
    db->dirty_count = 0;
    db->dirty_cap = 0;
    free(db->iface_dirty);
    db->iface_dirty = NULL;
    db->iface_dirty_count = 0;
    db->iface_dirty_cap = 0;
    pthread_mutex_unlock(&db->dirty_lock);

    pthread_mutex_destroy(&db->dirty_lock);
    pthread_mutex_destroy(&db->db_lock);
    free(db);
}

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
) {
    if (!db || !app_key || app_key[0] == '\0' || (bytes_in == 0 && bytes_out == 0)) {
        return;
    }
    int64_t hour_ts = (unix_sec / 3600) * 3600;

    pthread_mutex_lock(&db->dirty_lock);
    for (uint32_t i = 0; i < db->dirty_count; i++) {
        if (db->dirty[i].hour_ts == hour_ts && strcmp(db->dirty[i].app_key, app_key) == 0) {
            db->dirty[i].bytes_in += bytes_in;
            db->dirty[i].bytes_out += bytes_out;
            if (app_name && app_name[0] != '\0') {
                strlcpy(db->dirty[i].app_name, app_name, sizeof(db->dirty[i].app_name));
            }
            if (bundle_path) {
                strlcpy(db->dirty[i].bundle_path, bundle_path, sizeof(db->dirty[i].bundle_path));
            }
            db->dirty[i].is_proxy = is_proxy;
            db->dirty[i].is_system = is_system;
            pthread_mutex_unlock(&db->dirty_lock);
            return;
        }
    }

    if (db->dirty_count == db->dirty_cap) {
        uint32_t new_cap = db->dirty_cap == 0 ? 64 : db->dirty_cap * 2;
        dirty_entry_t *new_arr = (dirty_entry_t *)realloc(db->dirty, (size_t)new_cap * sizeof(dirty_entry_t));
        if (!new_arr) {
            pthread_mutex_unlock(&db->dirty_lock);
            return;
        }
        db->dirty = new_arr;
        db->dirty_cap = new_cap;
    }

    dirty_entry_t *e = &db->dirty[db->dirty_count++];
    memset(e, 0, sizeof(*e));
    e->hour_ts = hour_ts;
    strlcpy(e->app_key, app_key, sizeof(e->app_key));
    strlcpy(e->app_name, app_name ? app_name : app_key, sizeof(e->app_name));
    strlcpy(e->bundle_path, bundle_path ? bundle_path : "", sizeof(e->bundle_path));
    e->is_proxy = is_proxy;
    e->is_system = is_system;
    e->bytes_in = bytes_in;
    e->bytes_out = bytes_out;
    pthread_mutex_unlock(&db->dirty_lock);
}

void np_db_record_iface_delta(
    np_traffic_db_t *db,
    int64_t unix_sec,
    uint64_t bytes_in,
    uint64_t bytes_out
) {
    if (!db || (bytes_in == 0 && bytes_out == 0)) {
        return;
    }
    int64_t hour_ts = (unix_sec / 3600) * 3600;

    pthread_mutex_lock(&db->dirty_lock);
    for (uint32_t i = 0; i < db->iface_dirty_count; i++) {
        if (db->iface_dirty[i].hour_ts == hour_ts) {
            db->iface_dirty[i].bytes_in += bytes_in;
            db->iface_dirty[i].bytes_out += bytes_out;
            pthread_mutex_unlock(&db->dirty_lock);
            return;
        }
    }

    if (db->iface_dirty_count == db->iface_dirty_cap) {
        uint32_t new_cap = db->iface_dirty_cap == 0 ? 16 : db->iface_dirty_cap * 2;
        dirty_iface_entry_t *new_arr = (dirty_iface_entry_t *)realloc(db->iface_dirty, (size_t)new_cap * sizeof(dirty_iface_entry_t));
        if (!new_arr) {
            pthread_mutex_unlock(&db->dirty_lock);
            return;
        }
        db->iface_dirty = new_arr;
        db->iface_dirty_cap = new_cap;
    }

    dirty_iface_entry_t *e = &db->iface_dirty[db->iface_dirty_count++];
    e->hour_ts = hour_ts;
    e->bytes_in = bytes_in;
    e->bytes_out = bytes_out;
    pthread_mutex_unlock(&db->dirty_lock);
}

bool np_db_flush(np_traffic_db_t *db) {
    if (!db) {
        return false;
    }

    pthread_mutex_lock(&db->dirty_lock);
    dirty_entry_t *batch = db->dirty;
    uint32_t batch_count = db->dirty_count;
    db->dirty = NULL;
    db->dirty_count = 0;
    db->dirty_cap = 0;

    dirty_iface_entry_t *iface_batch = db->iface_dirty;
    uint32_t iface_batch_count = db->iface_dirty_count;
    db->iface_dirty = NULL;
    db->iface_dirty_count = 0;
    db->iface_dirty_cap = 0;
    pthread_mutex_unlock(&db->dirty_lock);

    if ((batch_count == 0 || !batch) && (iface_batch_count == 0 || !iface_batch)) {
        free(batch);
        free(iface_batch);
        return true;
    }

    static const char *kUpsertSQL =
        "INSERT INTO traffic_hourly "
        "(hour_ts, app_key, app_name, bundle_path, is_proxy, is_system, bytes_in, bytes_out) "
        "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8) "
        "ON CONFLICT(hour_ts, app_key) DO UPDATE SET "
        "  bytes_in = bytes_in + excluded.bytes_in, "
        "  bytes_out = bytes_out + excluded.bytes_out, "
        "  app_name = excluded.app_name, "
        "  bundle_path = excluded.bundle_path, "
        "  is_proxy = excluded.is_proxy, "
        "  is_system = excluded.is_system;";

    static const char *kUpsertIfaceSQL =
        "INSERT INTO interface_hourly (hour_ts, bytes_in, bytes_out) "
        "VALUES (?1, ?2, ?3) "
        "ON CONFLICT(hour_ts) DO UPDATE SET "
        "  bytes_in = bytes_in + excluded.bytes_in, "
        "  bytes_out = bytes_out + excluded.bytes_out;";

    bool ok = true;
    pthread_mutex_lock(&db->db_lock);
    if (!db->conn) {
        pthread_mutex_unlock(&db->db_lock);
        free(batch);
        free(iface_batch);
        return false;
    }

    if (sqlite3_exec(db->conn, "BEGIN IMMEDIATE;", NULL, NULL, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&db->db_lock);
        free(batch);
        free(iface_batch);
        return false;
    }

    if (batch_count > 0 && batch) {
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(db->conn, kUpsertSQL, -1, &stmt, NULL) != SQLITE_OK) {
            sqlite3_exec(db->conn, "ROLLBACK;", NULL, NULL, NULL);
            pthread_mutex_unlock(&db->db_lock);
            free(batch);
            free(iface_batch);
            return false;
        }

        for (uint32_t i = 0; i < batch_count; i++) {
            const dirty_entry_t *e = &batch[i];
            sqlite3_reset(stmt);
            sqlite3_clear_bindings(stmt);
            sqlite3_bind_int64(stmt, 1, e->hour_ts);
            sqlite3_bind_text(stmt, 2, e->app_key, -1, SQLITE_STATIC);
            sqlite3_bind_text(stmt, 3, e->app_name, -1, SQLITE_STATIC);
            sqlite3_bind_text(stmt, 4, e->bundle_path, -1, SQLITE_STATIC);
            sqlite3_bind_int(stmt, 5, e->is_proxy ? 1 : 0);
            sqlite3_bind_int(stmt, 6, e->is_system ? 1 : 0);
            sqlite3_bind_int64(stmt, 7, (sqlite3_int64)e->bytes_in);
            sqlite3_bind_int64(stmt, 8, (sqlite3_int64)e->bytes_out);
            if (sqlite3_step(stmt) != SQLITE_DONE) {
                ok = false;
                break;
            }
        }
        sqlite3_finalize(stmt);
    }

    if (ok && iface_batch_count > 0 && iface_batch) {
        sqlite3_stmt *istmt = NULL;
        if (sqlite3_prepare_v2(db->conn, kUpsertIfaceSQL, -1, &istmt, NULL) != SQLITE_OK) {
            ok = false;
        } else {
            for (uint32_t i = 0; i < iface_batch_count; i++) {
                const dirty_iface_entry_t *e = &iface_batch[i];
                sqlite3_reset(istmt);
                sqlite3_clear_bindings(istmt);
                sqlite3_bind_int64(istmt, 1, e->hour_ts);
                sqlite3_bind_int64(istmt, 2, (sqlite3_int64)e->bytes_in);
                sqlite3_bind_int64(istmt, 3, (sqlite3_int64)e->bytes_out);
                if (sqlite3_step(istmt) != SQLITE_DONE) {
                    ok = false;
                    break;
                }
            }
            sqlite3_finalize(istmt);
        }
    }

    if (ok) {
        if (sqlite3_exec(db->conn, "COMMIT;", NULL, NULL, NULL) != SQLITE_OK) {
            ok = false;
        }
    } else {
        sqlite3_exec(db->conn, "ROLLBACK;", NULL, NULL, NULL);
    }
    sqlite3_db_release_memory(db->conn);
    sqlite3_release_memory(1 << 20);
    pthread_mutex_unlock(&db->db_lock);
    free(batch);
    free(iface_batch);
    return ok;
}

uint32_t np_db_query_apps(
    np_traffic_db_t *db,
    int64_t start_ts,
    int64_t end_ts,
    bool exclude_proxy,
    np_app_traffic_t *out_apps,
    uint32_t max_count
) {
    if (!db || !out_apps || max_count == 0) {
        return 0;
    }
    np_db_flush(db);

    const char *sql = exclude_proxy
        ? "SELECT app_key, MAX(app_name), MAX(bundle_path), MAX(is_proxy), MAX(is_system), "
          "SUM(bytes_in), SUM(bytes_out) "
          "FROM traffic_hourly "
          "WHERE hour_ts >= ?1 AND hour_ts < ?2 AND is_proxy = 0 "
          "GROUP BY app_key "
          "ORDER BY (SUM(bytes_in) + SUM(bytes_out)) DESC "
          "LIMIT ?3;"
        : "SELECT app_key, MAX(app_name), MAX(bundle_path), MAX(is_proxy), MAX(is_system), "
          "SUM(bytes_in), SUM(bytes_out) "
          "FROM traffic_hourly "
          "WHERE hour_ts >= ?1 AND hour_ts < ?2 "
          "GROUP BY app_key "
          "ORDER BY MAX(is_proxy) ASC, (SUM(bytes_in) + SUM(bytes_out)) DESC "
          "LIMIT ?3;";

    pthread_mutex_lock(&db->db_lock);
    if (!db->conn) {
        pthread_mutex_unlock(&db->db_lock);
        return 0;
    }
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db->conn, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&db->db_lock);
        return 0;
    }
    sqlite3_bind_int64(stmt, 1, start_ts);
    sqlite3_bind_int64(stmt, 2, end_ts);
    sqlite3_bind_int(stmt, 3, (int)max_count);

    uint32_t count = 0;
    while (sqlite3_step(stmt) == SQLITE_ROW && count < max_count) {
        np_app_traffic_t *row = &out_apps[count++];
        memset(row, 0, sizeof(*row));
        const char *k = (const char *)sqlite3_column_text(stmt, 0);
        const char *n = (const char *)sqlite3_column_text(stmt, 1);
        const char *b = (const char *)sqlite3_column_text(stmt, 2);
        if (k) strlcpy(row->app_key, k, sizeof(row->app_key));
        if (n) strlcpy(row->app_name, n, sizeof(row->app_name));
        if (b) strlcpy(row->bundle_path, b, sizeof(row->bundle_path));
        row->is_proxy = sqlite3_column_int(stmt, 3) != 0;
        row->is_system = sqlite3_column_int(stmt, 4) != 0;
        sqlite3_int64 bi = sqlite3_column_int64(stmt, 5);
        sqlite3_int64 bo = sqlite3_column_int64(stmt, 6);
        row->total_rx = bi > 0 ? (uint64_t)bi : 0;
        row->total_tx = bo > 0 ? (uint64_t)bo : 0;
    }

    sqlite3_finalize(stmt);
    sqlite3_db_release_memory(db->conn);
    sqlite3_release_memory(1 << 20);
    pthread_mutex_unlock(&db->db_lock);
    return count;
}

uint32_t np_db_query_buckets(
    np_traffic_db_t *db,
    int64_t start_ts,
    int64_t end_ts,
    int64_t bucket_sec,
    bool exclude_proxy,
    np_time_bucket_t *out_buckets,
    uint32_t max_count
) {
    if (!db || !out_buckets || max_count == 0 || bucket_sec <= 0) {
        return 0;
    }
    np_db_flush(db);

    const char *sql = exclude_proxy
        ? "SELECT (hour_ts / ?3) * ?3 AS bkt, SUM(bytes_in), SUM(bytes_out) "
          "FROM traffic_hourly "
          "WHERE hour_ts >= ?1 AND hour_ts < ?2 AND is_proxy = 0 "
          "GROUP BY bkt ORDER BY bkt ASC LIMIT ?4;"
        : "SELECT (hour_ts / ?3) * ?3 AS bkt, SUM(bytes_in), SUM(bytes_out) "
          "FROM traffic_hourly "
          "WHERE hour_ts >= ?1 AND hour_ts < ?2 "
          "GROUP BY bkt ORDER BY bkt ASC LIMIT ?4;";

    pthread_mutex_lock(&db->db_lock);
    if (!db->conn) {
        pthread_mutex_unlock(&db->db_lock);
        return 0;
    }
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db->conn, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&db->db_lock);
        return 0;
    }
    sqlite3_bind_int64(stmt, 1, start_ts);
    sqlite3_bind_int64(stmt, 2, end_ts);
    sqlite3_bind_int64(stmt, 3, bucket_sec);
    sqlite3_bind_int(stmt, 4, (int)max_count);

    uint32_t count = 0;
    while (sqlite3_step(stmt) == SQLITE_ROW && count < max_count) {
        np_time_bucket_t *b = &out_buckets[count++];
        b->bucket_ts = sqlite3_column_int64(stmt, 0);
        sqlite3_int64 bi = sqlite3_column_int64(stmt, 1);
        sqlite3_int64 bo = sqlite3_column_int64(stmt, 2);
        b->bytes_in = bi > 0 ? (uint64_t)bi : 0;
        b->bytes_out = bo > 0 ? (uint64_t)bo : 0;
    }

    sqlite3_finalize(stmt);
    sqlite3_db_release_memory(db->conn);
    sqlite3_release_memory(1 << 20);
    pthread_mutex_unlock(&db->db_lock);
    return count;
}

uint32_t np_db_query_iface_buckets(
    np_traffic_db_t *db,
    int64_t start_ts,
    int64_t end_ts,
    int64_t bucket_sec,
    np_time_bucket_t *out_buckets,
    uint32_t max_count
) {
    if (!db || !out_buckets || max_count == 0 || bucket_sec <= 0) {
        return 0;
    }
    np_db_flush(db);

    static const char *sql =
        "SELECT (hour_ts / ?3) * ?3 AS bkt, SUM(bytes_in), SUM(bytes_out) "
        "FROM interface_hourly "
        "WHERE hour_ts >= ?1 AND hour_ts < ?2 "
        "GROUP BY bkt ORDER BY bkt ASC LIMIT ?4;";

    pthread_mutex_lock(&db->db_lock);
    if (!db->conn) {
        pthread_mutex_unlock(&db->db_lock);
        return 0;
    }
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db->conn, sql, -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&db->db_lock);
        return 0;
    }
    sqlite3_bind_int64(stmt, 1, start_ts);
    sqlite3_bind_int64(stmt, 2, end_ts);
    sqlite3_bind_int64(stmt, 3, bucket_sec);
    sqlite3_bind_int(stmt, 4, (int)max_count);

    uint32_t count = 0;
    while (sqlite3_step(stmt) == SQLITE_ROW && count < max_count) {
        np_time_bucket_t *b = &out_buckets[count++];
        b->bucket_ts = sqlite3_column_int64(stmt, 0);
        sqlite3_int64 bi = sqlite3_column_int64(stmt, 1);
        sqlite3_int64 bo = sqlite3_column_int64(stmt, 2);
        b->bytes_in = bi > 0 ? (uint64_t)bi : 0;
        b->bytes_out = bo > 0 ? (uint64_t)bo : 0;
    }

    sqlite3_finalize(stmt);
    sqlite3_db_release_memory(db->conn);
    sqlite3_release_memory(1 << 20);
    pthread_mutex_unlock(&db->db_lock);
    return count;
}

bool np_db_prune_older_than(np_traffic_db_t *db, int64_t cutoff_ts) {
    if (!db) {
        return false;
    }
    pthread_mutex_lock(&db->db_lock);
    if (!db->conn) {
        pthread_mutex_unlock(&db->db_lock);
        return false;
    }
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db->conn, "DELETE FROM traffic_hourly WHERE hour_ts < ?1;", -1, &stmt, NULL) != SQLITE_OK) {
        pthread_mutex_unlock(&db->db_lock);
        return false;
    }
    sqlite3_bind_int64(stmt, 1, cutoff_ts);
    bool ok = sqlite3_step(stmt) == SQLITE_DONE;
    sqlite3_finalize(stmt);

    if (ok) {
        sqlite3_stmt *istmt = NULL;
        if (sqlite3_prepare_v2(db->conn, "DELETE FROM interface_hourly WHERE hour_ts < ?1;", -1, &istmt, NULL) != SQLITE_OK) {
            ok = false;
        } else {
            sqlite3_bind_int64(istmt, 1, cutoff_ts);
            ok = sqlite3_step(istmt) == SQLITE_DONE;
            sqlite3_finalize(istmt);
        }
    }

    sqlite3_db_release_memory(db->conn);
    pthread_mutex_unlock(&db->db_lock);
    return ok;
}

bool np_db_clear_all(np_traffic_db_t *db) {
    if (!db) {
        return false;
    }
    pthread_mutex_lock(&db->dirty_lock);
    free(db->dirty);
    db->dirty = NULL;
    db->dirty_count = 0;
    db->dirty_cap = 0;
    free(db->iface_dirty);
    db->iface_dirty = NULL;
    db->iface_dirty_count = 0;
    db->iface_dirty_cap = 0;
    pthread_mutex_unlock(&db->dirty_lock);

    pthread_mutex_lock(&db->db_lock);
    if (!db->conn) {
        pthread_mutex_unlock(&db->db_lock);
        return false;
    }
    bool ok = sqlite3_exec(db->conn, "DELETE FROM traffic_hourly; DELETE FROM interface_hourly;", NULL, NULL, NULL) == SQLITE_OK;
    sqlite3_db_release_memory(db->conn);
    pthread_mutex_unlock(&db->db_lock);
    return ok;
}
