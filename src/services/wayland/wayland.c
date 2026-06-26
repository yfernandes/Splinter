#include "wayland.h"

#include <gdk/wayland/gdkwayland.h>
#include <glib.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <wayland-client.h>

// Generated client-protocol headers (wayland-scanner output, committed).
#include "generated/ext-session-lock-v1-client-protocol.h"
#include "generated/ext-idle-notify-v1-client-protocol.h"
#include "generated/wlr-foreign-toplevel-management-unstable-v1-client-protocol.h"
#include "generated/wlr-screencopy-unstable-v1-client-protocol.h"
#include "generated/idle-inhibit-unstable-v1-client-protocol.h"

struct ShellWaylandCtx {
    struct wl_display  *display;
    struct wl_registry *registry;

    // Bound globals — NULL if the compositor did not advertise them.
    struct wl_seat                          *seat;
    struct wl_shm                           *shm;
    struct wl_compositor                    *compositor;
    struct ext_session_lock_manager_v1      *session_lock_manager;
    struct ext_idle_notifier_v1             *idle_notifier;
    struct zwlr_foreign_toplevel_manager_v1 *toplevel_manager;
    struct zwlr_screencopy_manager_v1       *screencopy_manager;
    struct zwp_idle_inhibit_manager_v1      *idle_inhibit_manager;

    // Bare surface created on demand for idle inhibitor (needs a mapped surface).
    struct wl_surface                       *inhibitor_surface;

    ShellWaylandGlobalFn on_global;
    void                *user;
};

// ---------------------------------------------------------------------------
// wl_registry listener
// ---------------------------------------------------------------------------

static void registry_global_cb(
    void               *data,
    struct wl_registry *registry,
    uint32_t            name,
    const char         *interface,
    uint32_t            version
) {
    ShellWaylandCtx *ctx = data;

    if (ctx->on_global)
        ctx->on_global(interface, version, ctx->user);

#define BIND(iface, global_field, wl_iface, max_ver) \
    if (strcmp(interface, iface) == 0) { \
        uint32_t bind_ver = version < (max_ver) ? version : (max_ver); \
        ctx->global_field = wl_registry_bind(registry, name, &wl_iface, bind_ver); \
    }

    BIND("wl_seat",                           seat,                 wl_seat_interface,                           5)
    BIND("wl_shm",                            shm,                  wl_shm_interface,                            1)
    BIND("wl_compositor",                     compositor,           wl_compositor_interface,                     4)
    BIND("ext_session_lock_manager_v1",       session_lock_manager, ext_session_lock_manager_v1_interface,       1)
    BIND("ext_idle_notifier_v1",              idle_notifier,        ext_idle_notifier_v1_interface,              2)
    BIND("zwlr_foreign_toplevel_manager_v1",  toplevel_manager,     zwlr_foreign_toplevel_manager_v1_interface,  3)
    BIND("zwlr_screencopy_manager_v1",        screencopy_manager,   zwlr_screencopy_manager_v1_interface,        3)
    BIND("zwp_idle_inhibit_manager_v1",       idle_inhibit_manager, zwp_idle_inhibit_manager_v1_interface,       1)

#undef BIND
}

static void registry_global_remove_cb(
    void               *data,
    struct wl_registry *registry,
    uint32_t            name
) {
    (void)data;
    (void)registry;
    (void)name;
    // Global removal is rare and currently not acted on.  M08-T02+ may handle
    // seat/output removal if needed.
}

static const struct wl_registry_listener registry_listener = {
    .global        = registry_global_cb,
    .global_remove = registry_global_remove_cb,
};

// ---------------------------------------------------------------------------
// Module-level singleton (set by shell_wayland_on_activate)
// ---------------------------------------------------------------------------

static ShellWaylandCtx *g_wayland_ctx = NULL;

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

void shell_wayland_on_activate(ShellWaylandGlobalFn on_global, void *user) {
    GdkDisplay *gdk_display = gdk_display_get_default();
    if (!gdk_display) {
        g_warning("[wayland] no default GDK display — skipping Wayland init");
        return;
    }
    if (!GDK_IS_WAYLAND_DISPLAY(gdk_display)) {
        g_warning("[wayland] GDK display is not Wayland — skipping Wayland init");
        return;
    }

    struct wl_display *wl_display = gdk_wayland_display_get_wl_display(gdk_display);
    if (!wl_display) {
        g_warning("[wayland] gdk_wayland_display_get_wl_display returned NULL");
        return;
    }

    ShellWaylandCtx *ctx = calloc(1, sizeof(ShellWaylandCtx));
    if (!ctx) return;

    ctx->display   = wl_display;
    ctx->on_global = on_global;
    ctx->user      = user;

    ctx->registry = wl_display_get_registry(wl_display);
    if (!ctx->registry) {
        g_warning("[wayland] wl_display_get_registry failed");
        free(ctx);
        return;
    }

    wl_registry_add_listener(ctx->registry, &registry_listener, ctx);

    // Synchronous roundtrip: delivers all currently-advertised globals before
    // returning.  Safe here because we're on the GLib main-loop thread and GTK
    // has already completed its own registry roundtrip before on_activate fires.
    wl_display_roundtrip(wl_display);

    g_wayland_ctx = ctx;
    g_message("[wayland] Wayland foundation ready — GDK display shared");
}

ShellWaylandCtx *shell_wayland_get_ctx(void) {
    return g_wayland_ctx;
}

void shell_wayland_free(ShellWaylandCtx *ctx) {
    if (!ctx) return;

    if (ctx->idle_inhibit_manager) zwp_idle_inhibit_manager_v1_destroy(ctx->idle_inhibit_manager);
    if (ctx->inhibitor_surface)   wl_surface_destroy(ctx->inhibitor_surface);
    if (ctx->screencopy_manager)  zwlr_screencopy_manager_v1_destroy(ctx->screencopy_manager);
    if (ctx->toplevel_manager)    zwlr_foreign_toplevel_manager_v1_stop(ctx->toplevel_manager);
    if (ctx->idle_notifier)       ext_idle_notifier_v1_destroy(ctx->idle_notifier);
    if (ctx->session_lock_manager) ext_session_lock_manager_v1_destroy(ctx->session_lock_manager);
    if (ctx->seat)                wl_seat_release(ctx->seat);
    if (ctx->registry)            wl_registry_destroy(ctx->registry);

    free(ctx);
}

// ---------------------------------------------------------------------------
// Accessors
// ---------------------------------------------------------------------------

struct wl_seat *shell_wayland_get_seat(ShellWaylandCtx *ctx) {
    return ctx ? ctx->seat : NULL;
}

struct wl_shm *shell_wayland_get_shm(ShellWaylandCtx *ctx) {
    return ctx ? ctx->shm : NULL;
}

struct ext_session_lock_manager_v1 *shell_wayland_get_session_lock_manager(ShellWaylandCtx *ctx) {
    return ctx ? ctx->session_lock_manager : NULL;
}

struct ext_idle_notifier_v1 *shell_wayland_get_idle_notifier(ShellWaylandCtx *ctx) {
    return ctx ? ctx->idle_notifier : NULL;
}

struct zwlr_foreign_toplevel_manager_v1 *shell_wayland_get_toplevel_manager(ShellWaylandCtx *ctx) {
    return ctx ? ctx->toplevel_manager : NULL;
}

struct zwlr_screencopy_manager_v1 *shell_wayland_get_screencopy_manager(ShellWaylandCtx *ctx) {
    return ctx ? ctx->screencopy_manager : NULL;
}

struct zwp_idle_inhibit_manager_v1 *shell_wayland_get_idle_inhibit_manager(ShellWaylandCtx *ctx) {
    return ctx ? ctx->idle_inhibit_manager : NULL;
}

// Returns a bare wl_surface usable as the inhibitor anchor surface.
// Created on first call; committed so the compositor considers it extant.
// The choice of surface does not affect inhibition scope for wlroots compositors.
struct wl_surface *shell_wayland_get_inhibitor_surface(ShellWaylandCtx *ctx) {
    if (!ctx || !ctx->compositor) return NULL;
    if (!ctx->inhibitor_surface) {
        ctx->inhibitor_surface = wl_compositor_create_surface(ctx->compositor);
        if (ctx->inhibitor_surface)
            wl_surface_commit(ctx->inhibitor_surface);
    }
    return ctx->inhibitor_surface;
}
