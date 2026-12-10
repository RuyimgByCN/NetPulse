#include "CNetCore.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include <util.h>

extern char **environ;

typedef struct {
    char app_key[NP_MAX_APP_KEY];
    char app_name[NP_MAX_APP_NAME];
    char bundle_path[NP_MAX_BUNDLE_PATH];
    bool is_proxy;
    bool is_system;
    uint64_t sample_in;
    uint64_t sample_out;
    uint64_t rx_bps;
    uint64_t tx_bps;
    uint64_t total_rx;
    uint64_t total_tx;
    uint32_t proc_count;
    bool touched_in_sample;
} app_bucket_t;

struct np_nettop_engine {
    np_proc_resolver_t *resolver;
    np_traffic_db_t *db;

    pthread_mutex_t state_lock;
    pthread_t reader_thread;
    bool thread_running;

    pid_t child_pid;
    int pty_master_fd;

    bool stop_requested;
    bool paused;
    uint32_t interval_sec;
    uint32_t pending_interval_sec;
    bool restart_for_interval;

    app_bucket_t *apps;
    uint32_t app_count;
    uint32_t app_cap;

    uint32_t sample_index;
    bool sample_committed;
    uint64_t last_header_ns;
    double current_sample_dt;
};

int np_nettop_parse_csv_line(
    const char *line,
    size_t len,
    char *out_name,
    size_t name_cap,
    int32_t *out_pid,
    uint64_t *out_in,
    uint64_t *out_out
) {
    if (!line || len == 0 || !out_name || name_cap == 0 || !out_pid || !out_in || !out_out) {
        return 0;
    }

    while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r' || line[len - 1] == ' ')) {
        len--;
    }
    if (len == 0) {
        return 0;
    }

    if (len >= 19 && strncmp(line, ",bytes_in,bytes_out", 19) == 0) {
        return 1;
    }

    /* nettop -L CSV lines end with a trailing comma */
    if (line[len - 1] == ',') {
        len--;
    }
    if (len == 0) {
        return 0;
    }

    /* Find last comma -> bytes_out */
    ssize_t comma2 = -1;
    for (ssize_t i = (ssize_t)len - 1; i >= 0; i--) {
        if (line[i] == ',') {
            comma2 = i;
            break;
        }
    }
    if (comma2 <= 0) {
        return 0;
    }

    /* Find previous comma -> bytes_in */
    ssize_t comma1 = -1;
    for (ssize_t i = comma2 - 1; i >= 0; i--) {
        if (line[i] == ',') {
            comma1 = i;
            break;
        }
    }
    if (comma1 <= 0) {
        return 0;
    }

    /* Parse bytes_in and bytes_out */
    char num_buf[32];
    size_t in_len = (size_t)(comma2 - comma1 - 1);
    size_t out_len = len - (size_t)(comma2 + 1);
    if (in_len == 0 || in_len >= sizeof(num_buf) || out_len == 0 || out_len >= sizeof(num_buf)) {
        return 0;
    }

    memcpy(num_buf, line + comma1 + 1, in_len);
    num_buf[in_len] = '\0';
    char *endptr = NULL;
    uint64_t bytes_in = strtoull(num_buf, &endptr, 10);
    if (!endptr || *endptr != '\0') {
        return 0;
    }

    memcpy(num_buf, line + comma2 + 1, out_len);
    num_buf[out_len] = '\0';
    endptr = NULL;
    uint64_t bytes_out = strtoull(num_buf, &endptr, 10);
    if (!endptr || *endptr != '\0') {
        return 0;
    }

    /* Parse <proc_name>.<pid> from [0 .. comma1) */
    ssize_t dot = -1;
    for (ssize_t i = comma1 - 1; i >= 0; i--) {
        if (line[i] == '.') {
            dot = i;
            break;
        }
    }
    if (dot <= 0 || dot + 1 >= comma1) {
        return 0;
    }

    size_t pid_len = (size_t)(comma1 - dot - 1);
    if (pid_len == 0 || pid_len >= sizeof(num_buf)) {
        return 0;
    }
    memcpy(num_buf, line + dot + 1, pid_len);
    num_buf[pid_len] = '\0';
    endptr = NULL;
    long pid_val = strtol(num_buf, &endptr, 10);
    if (!endptr || *endptr != '\0' || pid_val < 0 || pid_val > INT32_MAX) {
        return 0;
    }

    size_t name_len = (size_t)dot;
    if (name_len >= name_cap) {
        name_len = name_cap - 1;
    }
    memcpy(out_name, line, name_len);
    out_name[name_len] = '\0';

    *out_pid = (int32_t)pid_val;
    *out_in = bytes_in;
    *out_out = bytes_out;
    return 2;
}

static app_bucket_t *find_or_add_app(
    np_nettop_engine_t *engine,
    const char *app_key,
    const char *app_name,
    const char *bundle_path,
    bool is_proxy,
    bool is_system
) {
    for (uint32_t i = 0; i < engine->app_count; i++) {
        if (strcmp(engine->apps[i].app_key, app_key) == 0) {
            app_bucket_t *b = &engine->apps[i];
            b->is_proxy = is_proxy;
            b->is_system = is_system;
            return b;
        }
    }
    if (engine->app_count == engine->app_cap) {
        uint32_t new_cap = engine->app_cap == 0 ? 32 : engine->app_cap * 2;
        app_bucket_t *new_arr = (app_bucket_t *)realloc(engine->apps, (size_t)new_cap * sizeof(app_bucket_t));
        if (!new_arr) {
            return NULL;
        }
        engine->apps = new_arr;
        engine->app_cap = new_cap;
    }
    app_bucket_t *b = &engine->apps[engine->app_count++];
    memset(b, 0, sizeof(*b));
    strlcpy(b->app_key, app_key, sizeof(b->app_key));
    strlcpy(b->app_name, app_name, sizeof(b->app_name));
    strlcpy(b->bundle_path, bundle_path ? bundle_path : "", sizeof(b->bundle_path));
    b->is_proxy = is_proxy;
    b->is_system = is_system;
    return b;
}

static void commit_sample_unlocked(np_nettop_engine_t *engine) {
    if (engine->sample_committed) {
        return;
    }
    engine->sample_committed = true;

    if (engine->sample_index == 1) {
        /* Sample 1 is cumulative since boot/process start: baseline only */
        for (uint32_t i = 0; i < engine->app_count; i++) {
            engine->apps[i].sample_in = 0;
            engine->apps[i].sample_out = 0;
            engine->apps[i].rx_bps = 0;
            engine->apps[i].tx_bps = 0;
            engine->apps[i].touched_in_sample = false;
        }
        return;
    }

    if (engine->sample_index < 2) {
        return;
    }

    double dt_sec = engine->current_sample_dt;
    bool valid_dt = (dt_sec >= 0.1 && dt_sec <= 15.0);

    int64_t now_unix = (int64_t)time(NULL);
    for (uint32_t i = 0; i < engine->app_count; i++) {
        app_bucket_t *b = &engine->apps[i];
        if (valid_dt && b->touched_in_sample) {
            b->rx_bps = (uint64_t)((double)b->sample_in / dt_sec);
            b->tx_bps = (uint64_t)((double)b->sample_out / dt_sec);
            b->total_rx += b->sample_in;
            b->total_tx += b->sample_out;
            if (engine->db && (b->sample_in > 0 || b->sample_out > 0)) {
                np_db_record_delta(
                    engine->db,
                    now_unix,
                    b->app_key,
                    b->app_name,
                    b->bundle_path,
                    b->is_proxy,
                    b->is_system,
                    b->sample_in,
                    b->sample_out
                );
            }
        } else {
            b->rx_bps = 0;
            b->tx_bps = 0;
        }
        if (!b->touched_in_sample) {
            b->proc_count = 0;
        }
        b->sample_in = 0;
        b->sample_out = 0;
        b->touched_in_sample = false;
    }
}

static bool spawn_nettop_child(np_nettop_engine_t *engine, uint32_t interval_sec) {
    int master_fd = -1;
    int slave_fd = -1;
    if (openpty(&master_fd, &slave_fd, NULL, NULL, NULL) != 0) {
        return false;
    }

    struct termios tio;
    if (tcgetattr(slave_fd, &tio) == 0) {
        tio.c_lflag &= ~(tcflag_t)(ECHO | ECHONL);
        tio.c_oflag &= ~(tcflag_t)(ONLCR);
        tcsetattr(slave_fd, TCSANOW, &tio);
    }

    fcntl(master_fd, F_SETFD, FD_CLOEXEC);

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, slave_fd, STDIN_FILENO);
    posix_spawn_file_actions_adddup2(&actions, slave_fd, STDOUT_FILENO);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addclose(&actions, master_fd);
    posix_spawn_file_actions_addclose(&actions, slave_fd);

    char interval_str[16];
    snprintf(interval_str, sizeof(interval_str), "%u", interval_sec < 1 ? 1 : interval_sec);

    char *argv[] = {
        "/usr/bin/nettop",
        "-P",
        "-L", "0",
        "-d",
        "-s", interval_str,
        "-n",
        "-x",
        "-J", "bytes_in,bytes_out",
        NULL
    };

    pid_t pid = -1;
    int rc = posix_spawn(&pid, "/usr/bin/nettop", &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);

    close(slave_fd);

    if (rc != 0 || pid <= 0) {
        close(master_fd);
        return false;
    }

    /* Keep master_fd OPEN until shutdown: TTY makes nettop line-buffered and prevents stdin EOF busy-loop */
    pthread_mutex_lock(&engine->state_lock);
    engine->child_pid = pid;
    engine->pty_master_fd = master_fd;
    engine->sample_index = 0;
    engine->sample_committed = true;
    engine->last_header_ns = 0;
    engine->current_sample_dt = 0.0;
    pthread_mutex_unlock(&engine->state_lock);
    return true;
}

static void terminate_nettop_child(np_nettop_engine_t *engine) {
    pthread_mutex_lock(&engine->state_lock);
    pid_t pid = engine->child_pid;
    int mfd = engine->pty_master_fd;
    engine->child_pid = -1;
    engine->pty_master_fd = -1;
    pthread_mutex_unlock(&engine->state_lock);

    if (mfd >= 0) {
        close(mfd);
    }

    if (pid > 0) {
        kill(pid, SIGTERM);
        int status = 0;
        for (int i = 0; i < 25; i++) {
            pid_t w = waitpid(pid, &status, WNOHANG);
            if (w == pid || (w < 0 && errno == ECHILD)) {
                return;
            }
            usleep(20000);
        }
        kill(pid, SIGKILL);
        waitpid(pid, &status, 0);
    }
}

static void process_line(np_nettop_engine_t *engine, const char *line, size_t len) {
    char proc_name[NP_MAX_APP_NAME];
    int32_t pid = 0;
    uint64_t bytes_in = 0;
    uint64_t bytes_out = 0;

    int kind = np_nettop_parse_csv_line(line, len, proc_name, sizeof(proc_name), &pid, &bytes_in, &bytes_out);
    if (kind == 0) {
        return;
    }

    if (kind == 1) {
        uint64_t now_ns = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        pthread_mutex_lock(&engine->state_lock);
        if (engine->sample_index > 0 && !engine->sample_committed) {
            commit_sample_unlocked(engine);
        }
        if (engine->last_header_ns > 0 && now_ns > engine->last_header_ns) {
            engine->current_sample_dt = (double)(now_ns - engine->last_header_ns) / 1e9;
        } else {
            engine->current_sample_dt = 0.0;
        }
        engine->last_header_ns = now_ns;
        engine->sample_index++;
        engine->sample_committed = false;
        pthread_mutex_unlock(&engine->state_lock);
        return;
    }

    char app_key[NP_MAX_APP_KEY];
    char app_name[NP_MAX_APP_NAME];
    char bundle_path[NP_MAX_BUNDLE_PATH];
    bool is_proxy = false;
    bool is_system = false;

    if (engine->resolver) {
        np_proc_resolver_resolve(
            engine->resolver,
            pid,
            proc_name,
            app_key, sizeof(app_key),
            app_name, sizeof(app_name),
            bundle_path, sizeof(bundle_path),
            &is_proxy,
            &is_system
        );
    } else {
        strlcpy(app_key, proc_name, sizeof(app_key));
        strlcpy(app_name, proc_name, sizeof(app_name));
        bundle_path[0] = '\0';
        is_proxy = np_proc_is_proxy_name(NULL, proc_name);
    }

    pthread_mutex_lock(&engine->state_lock);
    if (engine->sample_index >= 1) {
        app_bucket_t *b = find_or_add_app(engine, app_key, app_name, bundle_path, is_proxy, is_system);
        if (b) {
            if (!b->touched_in_sample) {
                b->proc_count = 0;
                b->touched_in_sample = true;
            }
            b->proc_count++;
            if (engine->sample_index >= 2) {
                b->sample_in += bytes_in;
                b->sample_out += bytes_out;
            }
        }
    }
    pthread_mutex_unlock(&engine->state_lock);
}

static void *reader_loop(void *arg) {
    np_nettop_engine_t *engine = (np_nettop_engine_t *)arg;
    char *read_buf = (char *)malloc(8192);
    if (!read_buf) {
        return NULL;
    }

    while (1) {
        pthread_mutex_lock(&engine->state_lock);
        bool stop = engine->stop_requested;
        bool paused = engine->paused;
        if (engine->restart_for_interval) {
            engine->interval_sec = engine->pending_interval_sec;
            engine->restart_for_interval = false;
        }
        uint32_t interval = engine->interval_sec;
        pthread_mutex_unlock(&engine->state_lock);

        if (stop) {
            break;
        }
        if (paused) {
            usleep(150000);
            continue;
        }

        if (!spawn_nettop_child(engine, interval)) {
            usleep(1000000);
            continue;
        }

        size_t carry = 0;
        while (1) {
            pthread_mutex_lock(&engine->state_lock);
            int fd = engine->pty_master_fd;
            bool should_break = engine->stop_requested || engine->paused || engine->restart_for_interval;
            pthread_mutex_unlock(&engine->state_lock);

            if (should_break || fd < 0) {
                break;
            }

            struct pollfd pfd;
            pfd.fd = fd;
            pfd.events = POLLIN;
            pfd.revents = 0;
            int pr = poll(&pfd, 1, 150);

            if (pr == 0) {
                /* 150ms idle gap: nettop finished emitting the current sample burst */
                pthread_mutex_lock(&engine->state_lock);
                if (engine->sample_index >= 1 && !engine->sample_committed) {
                    commit_sample_unlocked(engine);
                }
                pthread_mutex_unlock(&engine->state_lock);
                continue;
            }
            if (pr < 0) {
                if (errno == EINTR) {
                    continue;
                }
                break;
            }

            if (pfd.revents & POLLIN) {
                ssize_t n = read(fd, read_buf + carry, 8191 - carry);
                if (n > 0) {
                    size_t total = carry + (size_t)n;
                    size_t line_start = 0;
                    for (size_t i = 0; i < total; i++) {
                        if (read_buf[i] == '\n') {
                            process_line(engine, read_buf + line_start, i - line_start);
                            line_start = i + 1;
                        }
                    }
                    carry = total - line_start;
                    if (carry > 0 && line_start > 0) {
                        memmove(read_buf, read_buf + line_start, carry);
                    }
                    if (carry >= 8191) {
                        carry = 0;
                    }
                } else if (n < 0 && errno == EINTR) {
                    continue;
                } else {
                    break;
                }
            } else if (pfd.revents & (POLLHUP | POLLERR | POLLNVAL)) {
                break;
            }
        }

        terminate_nettop_child(engine);

        pthread_mutex_lock(&engine->state_lock);
        bool immediate_restart = engine->restart_for_interval && !engine->stop_requested && !engine->paused;
        bool stopping = engine->stop_requested || engine->paused;
        /* Reset live bps on child exit */
        for (uint32_t i = 0; i < engine->app_count; i++) {
            engine->apps[i].rx_bps = 0;
            engine->apps[i].tx_bps = 0;
            engine->apps[i].sample_in = 0;
            engine->apps[i].sample_out = 0;
            engine->apps[i].touched_in_sample = false;
        }
        pthread_mutex_unlock(&engine->state_lock);

        if (!stopping && !immediate_restart) {
            usleep(1000000);
        }
    }

    free(read_buf);
    return NULL;
}

np_nettop_engine_t *np_nettop_create(np_proc_resolver_t *resolver, np_traffic_db_t *db) {
    np_nettop_engine_t *engine = (np_nettop_engine_t *)calloc(1, sizeof(np_nettop_engine_t));
    if (!engine) {
        return NULL;
    }
    engine->resolver = resolver;
    engine->db = db;
    engine->child_pid = -1;
    engine->pty_master_fd = -1;
    engine->interval_sec = 1;
    engine->sample_committed = true;
    pthread_mutex_init(&engine->state_lock, NULL);
    return engine;
}

void np_nettop_destroy(np_nettop_engine_t *engine) {
    if (!engine) {
        return;
    }
    np_nettop_stop(engine);
    free(engine->apps);
    pthread_mutex_destroy(&engine->state_lock);
    free(engine);
}

bool np_nettop_start(np_nettop_engine_t *engine, uint32_t interval_sec) {
    if (!engine) {
        return false;
    }
    pthread_mutex_lock(&engine->state_lock);
    if (engine->thread_running) {
        pthread_mutex_unlock(&engine->state_lock);
        return true;
    }
    engine->stop_requested = false;
    engine->paused = false;
    engine->interval_sec = interval_sec < 1 ? 1 : interval_sec;
    engine->restart_for_interval = false;
    if (pthread_create(&engine->reader_thread, NULL, reader_loop, engine) != 0) {
        pthread_mutex_unlock(&engine->state_lock);
        return false;
    }
    engine->thread_running = true;
    pthread_mutex_unlock(&engine->state_lock);
    return true;
}

void np_nettop_stop(np_nettop_engine_t *engine) {
    if (!engine) {
        return;
    }
    pthread_mutex_lock(&engine->state_lock);
    if (!engine->thread_running) {
        pthread_mutex_unlock(&engine->state_lock);
        return;
    }
    engine->stop_requested = true;
    pid_t pid = engine->child_pid;
    pthread_mutex_unlock(&engine->state_lock);

    if (pid > 0) {
        kill(pid, SIGTERM);
    }

    pthread_join(engine->reader_thread, NULL);
    terminate_nettop_child(engine);

    pthread_mutex_lock(&engine->state_lock);
    engine->thread_running = false;
    free(engine->apps);
    engine->apps = NULL;
    engine->app_count = 0;
    engine->app_cap = 0;
    pthread_mutex_unlock(&engine->state_lock);
}

void np_nettop_set_interval(np_nettop_engine_t *engine, uint32_t interval_sec) {
    if (!engine) {
        return;
    }
    uint32_t clamped = interval_sec < 1 ? 1 : interval_sec;
    pthread_mutex_lock(&engine->state_lock);
    if (engine->interval_sec == clamped && !engine->restart_for_interval) {
        pthread_mutex_unlock(&engine->state_lock);
        return;
    }
    if (engine->paused) {
        engine->interval_sec = clamped;
        engine->restart_for_interval = false;
        pthread_mutex_unlock(&engine->state_lock);
        return;
    }
    engine->pending_interval_sec = clamped;
    engine->restart_for_interval = true;
    pid_t pid = engine->child_pid;
    pthread_mutex_unlock(&engine->state_lock);

    if (pid > 0) {
        kill(pid, SIGTERM);
    }
}

void np_nettop_pause(np_nettop_engine_t *engine) {
    if (!engine) {
        return;
    }
    pthread_mutex_lock(&engine->state_lock);
    engine->paused = true;
    pid_t pid = engine->child_pid;
    pthread_mutex_unlock(&engine->state_lock);

    if (pid > 0) {
        kill(pid, SIGTERM);
    }
}

void np_nettop_resume(np_nettop_engine_t *engine) {
    if (!engine) {
        return;
    }
    pthread_mutex_lock(&engine->state_lock);
    engine->paused = false;
    pthread_mutex_unlock(&engine->state_lock);
}

uint32_t np_nettop_get_snapshot(np_nettop_engine_t *engine, np_app_traffic_t *out_apps, uint32_t max_count) {
    if (!engine || !out_apps || max_count == 0) {
        return 0;
    }
    pthread_mutex_lock(&engine->state_lock);
    uint32_t written = 0;
    for (uint32_t i = 0; i < engine->app_count && written < max_count; i++) {
        const app_bucket_t *b = &engine->apps[i];
        if (b->rx_bps == 0 && b->tx_bps == 0 && b->total_rx == 0 && b->total_tx == 0) {
            continue;
        }
        np_app_traffic_t *dst = &out_apps[written++];
        strlcpy(dst->app_key, b->app_key, sizeof(dst->app_key));
        strlcpy(dst->app_name, b->app_name, sizeof(dst->app_name));
        strlcpy(dst->bundle_path, b->bundle_path, sizeof(dst->bundle_path));
        dst->rx_bps = b->rx_bps;
        dst->tx_bps = b->tx_bps;
        dst->total_rx = b->total_rx;
        dst->total_tx = b->total_tx;
        dst->is_proxy = b->is_proxy;
        dst->is_system = b->is_system;
        dst->proc_count = b->proc_count;
    }
    pthread_mutex_unlock(&engine->state_lock);
    return written;
}
