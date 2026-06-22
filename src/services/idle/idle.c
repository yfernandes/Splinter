#include "idle.h"

#include <glib.h>
#include <wayland-client.h>

#include "../wayland/generated/ext-idle-notify-v1-client-protocol.h"

#define MAX_TIMEOUTS 16

typedef struct {
    struct ext_idle_notification_v1 *notification;
    uint32_t timeout_ms;
} IdleEntry;

static struct {
    struct ext_idle_notifier_v1 *notifier;
    struct wl_seat              *seat;
    IdleEntry                    entries[MAX_TIMEOUTS];
    uint32_t                     count;
} g_idle;

static void on_idled(void *data, struct ext_idle_notification_v1 *notif) {
    (void)notif;
    IdleEntry *e = data;
    g_message("[idle] idled (timeout %u ms)", e->timeout_ms);
    zig_idle_on_idled(e->timeout_ms);
}

static void on_resumed(void *data, struct ext_idle_notification_v1 *notif) {
    (void)notif;
    IdleEntry *e = data;
    g_message("[idle] resumed (timeout %u ms)", e->timeout_ms);
    zig_idle_on_resumed(e->timeout_ms);
}

static const struct ext_idle_notification_v1_listener notification_listener = {
    .idled   = on_idled,
    .resumed = on_resumed,
};

bool shell_idle_init(struct ext_idle_notifier_v1 *notifier, struct wl_seat *seat) {
    if (!notifier || !seat) {
        g_warning("[idle] notifier or seat is NULL — idle notify unavailable");
        return false;
    }
    g_idle.notifier = notifier;
    g_idle.seat     = seat;
    g_idle.count    = 0;
    g_message("[idle] idle notify ready");
    return true;
}

bool shell_idle_add_timeout(uint32_t timeout_ms) {
    if (!g_idle.notifier || !g_idle.seat) {
        g_warning("[idle] shell_idle_add_timeout: not initialised");
        return false;
    }
    if (g_idle.count >= MAX_TIMEOUTS) {
        g_warning("[idle] too many timeouts (max %d)", MAX_TIMEOUTS);
        return false;
    }

    IdleEntry *e = &g_idle.entries[g_idle.count];
    e->timeout_ms   = timeout_ms;
    e->notification = ext_idle_notifier_v1_get_idle_notification(
        g_idle.notifier, timeout_ms, g_idle.seat);
    if (!e->notification) {
        g_warning("[idle] failed to create notification for %u ms", timeout_ms);
        return false;
    }

    ext_idle_notification_v1_add_listener(e->notification, &notification_listener, e);
    g_idle.count++;
    g_message("[idle] registered timeout %u ms", timeout_ms);
    return true;
}

void shell_idle_free(void) {
    for (uint32_t i = 0; i < g_idle.count; i++) {
        if (g_idle.entries[i].notification)
            ext_idle_notification_v1_destroy(g_idle.entries[i].notification);
    }
    g_idle.count    = 0;
    g_idle.notifier = NULL;
    g_idle.seat     = NULL;
}
