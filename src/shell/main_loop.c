#include <gtk/gtk.h>

#include "shell.h"

typedef struct { shell_idle_fn fn; void *ctx; } IdleData;

static gboolean idle_dispatch(gpointer data) {
    IdleData *d = data;
    d->fn(d->ctx);
    g_free(d);
    return G_SOURCE_REMOVE;
}

void shell_schedule_idle(shell_idle_fn fn, void *ctx) {
    IdleData *d = g_new(IdleData, 1);
    d->fn = fn;
    d->ctx = ctx;
    g_idle_add(idle_dispatch, d);
}

uint32_t shell_timer_add(unsigned int interval_ms, shell_timer_fn fn, void *user_data) {
    return (uint32_t)g_timeout_add(interval_ms, (GSourceFunc)fn, user_data);
}

void shell_timer_remove(uint32_t source_id) {
    if (source_id != 0)
        g_source_remove((guint)source_id);
}

typedef struct { shell_fd_fn fn; void *user_data; } FdData;

static gboolean fd_dispatch(GIOChannel *chan, GIOCondition cond, gpointer data) {
    (void)cond;
    FdData *d = data;
    int fd = g_io_channel_unix_get_fd(chan);
    int keep = d->fn(fd, d->user_data);
    if (!keep) {
        g_free(d);
        return G_SOURCE_REMOVE;
    }
    return G_SOURCE_CONTINUE;
}

uint32_t shell_fd_add(int fd, shell_fd_fn fn, void *user_data) {
    FdData *d = g_new(FdData, 1);
    d->fn = fn;
    d->user_data = user_data;
    GIOChannel *chan = g_io_channel_unix_new(fd);
    guint source_id = g_io_add_watch(chan, G_IO_IN | G_IO_HUP | G_IO_ERR, fd_dispatch, d);
    g_io_channel_unref(chan);
    return (uint32_t)source_id;
}

void shell_fd_remove(uint32_t source_id) {
    if (source_id != 0)
        g_source_remove((guint)source_id);
}
