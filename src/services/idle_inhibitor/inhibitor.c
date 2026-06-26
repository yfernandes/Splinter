#include "inhibitor.h"

#include <glib.h>
#include <stdbool.h>
#include <wayland-client.h>

#include "../wayland/generated/idle-inhibit-unstable-v1-client-protocol.h"

static struct {
    struct zwp_idle_inhibit_manager_v1 *manager;
    struct wl_surface                  *surface;
    struct zwp_idle_inhibitor_v1       *inhibitor;
} g_inh;

bool shell_inhibitor_init(struct zwp_idle_inhibit_manager_v1 *manager,
                          struct wl_surface                  *surface) {
    if (!manager || !surface) {
        g_warning("[idle-inhibitor] manager or surface is NULL — idle inhibit unavailable");
        return false;
    }
    g_inh.manager  = manager;
    g_inh.surface  = surface;
    g_inh.inhibitor = NULL;
    g_message("[idle-inhibitor] ready");
    return true;
}

bool shell_inhibitor_enable(void) {
    if (!g_inh.manager || !g_inh.surface) {
        g_warning("[idle-inhibitor] enable called before init");
        return false;
    }
    if (g_inh.inhibitor) return true;
    g_inh.inhibitor = zwp_idle_inhibit_manager_v1_create_inhibitor(
        g_inh.manager, g_inh.surface);
    if (!g_inh.inhibitor) {
        g_warning("[idle-inhibitor] failed to create inhibitor object");
        return false;
    }
    g_message("[idle-inhibitor] enabled");
    return true;
}

void shell_inhibitor_disable(void) {
    if (!g_inh.inhibitor) return;
    zwp_idle_inhibitor_v1_destroy(g_inh.inhibitor);
    g_inh.inhibitor = NULL;
    g_message("[idle-inhibitor] disabled");
}

bool shell_inhibitor_is_enabled(void) {
    return g_inh.inhibitor != NULL;
}

void shell_inhibitor_free(void) {
    shell_inhibitor_disable();
    g_inh.manager = NULL;
    g_inh.surface = NULL;
}
