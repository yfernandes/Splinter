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
