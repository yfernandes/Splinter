#include "toplevels.h"

#include <glib.h>
#include <stdlib.h>
#include <string.h>
#include <wayland-client.h>
#include <wayland-client-core.h>

#include "../wayland/generated/wlr-foreign-toplevel-management-unstable-v1-client-protocol.h"

// Each toplevel gets its own heap allocation so the pointer passed to
// wl_proxy_add_listener remains stable even as the list grows or shrinks.
typedef struct ToplevelEntry ToplevelEntry;
struct ToplevelEntry {
    struct zwlr_foreign_toplevel_handle_v1 *handle;
    ShellToplevelInfo committed; // last published state (after done)
    ShellToplevelInfo pending;   // accumulating changes before done
    ToplevelEntry    *next;
    ToplevelEntry    *prev;
};

static struct {
    struct zwlr_foreign_toplevel_manager_v1 *manager;
    struct wl_seat                          *seat;
    ToplevelEntry                           *head;
    uint32_t                                 count;
} g_top;

// ---------------------------------------------------------------------------
// Linked-list helpers
// ---------------------------------------------------------------------------

static ToplevelEntry *find_by_id(uint32_t id) {
    for (ToplevelEntry *e = g_top.head; e; e = e->next)
        if (e->committed.id == id) return e;
    return NULL;
}

static ToplevelEntry *find_by_handle(struct zwlr_foreign_toplevel_handle_v1 *handle) {
    for (ToplevelEntry *e = g_top.head; e; e = e->next)
        if (e->handle == handle) return e;
    return NULL;
}

static void list_insert(ToplevelEntry *e) {
    e->prev = NULL;
    e->next = g_top.head;
    if (g_top.head) g_top.head->prev = e;
    g_top.head = e;
    g_top.count++;
}

static void list_remove(ToplevelEntry *e) {
    if (e->prev) e->prev->next = e->next; else g_top.head = e->next;
    if (e->next) e->next->prev = e->prev;
    g_top.count--;
}

// ---------------------------------------------------------------------------
// Handle listener callbacks
// ---------------------------------------------------------------------------

static void handle_title(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle,
                          const char *title) {
    (void)handle;
    ToplevelEntry *e = data;
    strncpy(e->pending.title, title ? title : "", sizeof(e->pending.title) - 1);
    e->pending.title[sizeof(e->pending.title) - 1] = '\0';
}

static void handle_app_id(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle,
                           const char *app_id) {
    (void)handle;
    ToplevelEntry *e = data;
    strncpy(e->pending.app_id, app_id ? app_id : "", sizeof(e->pending.app_id) - 1);
    e->pending.app_id[sizeof(e->pending.app_id) - 1] = '\0';
}

static void handle_output_enter(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle,
                                 struct wl_output *output) {
    (void)data; (void)handle; (void)output;
}

static void handle_output_leave(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle,
                                 struct wl_output *output) {
    (void)data; (void)handle; (void)output;
}

static void handle_state(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle,
                          struct wl_array *state) {
    (void)handle;
    ToplevelEntry *e = data;
    e->pending.minimized  = false;
    e->pending.maximized  = false;
    e->pending.activated  = false;
    e->pending.fullscreen = false;
    uint32_t *s;
    wl_array_for_each(s, state) {
        switch ((enum zwlr_foreign_toplevel_handle_v1_state)*s) {
        case ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_MAXIMIZED:  e->pending.maximized  = true; break;
        case ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_MINIMIZED:  e->pending.minimized  = true; break;
        case ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_ACTIVATED:  e->pending.activated  = true; break;
        case ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_FULLSCREEN: e->pending.fullscreen = true; break;
        }
    }
}

static void handle_done(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle) {
    (void)handle;
    ToplevelEntry *e = data;
    // Commit pending → committed (ID stays; everything else updates).
    e->committed.minimized  = e->pending.minimized;
    e->committed.maximized  = e->pending.maximized;
    e->committed.activated  = e->pending.activated;
    e->committed.fullscreen = e->pending.fullscreen;
    e->committed.parent_id  = e->pending.parent_id;
    memcpy(e->committed.title,  e->pending.title,  sizeof(e->committed.title));
    memcpy(e->committed.app_id, e->pending.app_id, sizeof(e->committed.app_id));
    zig_toplevels_changed();
}

static void handle_closed(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle) {
    (void)handle;
    ToplevelEntry *e = data;
    list_remove(e);
    zwlr_foreign_toplevel_handle_v1_destroy(e->handle);
    free(e);
    zig_toplevels_changed();
}

static void handle_parent(void *data, struct zwlr_foreign_toplevel_handle_v1 *handle,
                           struct zwlr_foreign_toplevel_handle_v1 *parent) {
    (void)handle;
    ToplevelEntry *e = data;
    e->pending.parent_id = parent
        ? (uint32_t)wl_proxy_get_id((struct wl_proxy *)parent)
        : 0;
}

static const struct zwlr_foreign_toplevel_handle_v1_listener handle_listener = {
    .title        = handle_title,
    .app_id       = handle_app_id,
    .output_enter = handle_output_enter,
    .output_leave = handle_output_leave,
    .state        = handle_state,
    .done         = handle_done,
    .closed       = handle_closed,
    .parent       = handle_parent,
};

// ---------------------------------------------------------------------------
// Manager listener callbacks
// ---------------------------------------------------------------------------

static void manager_toplevel(void *data, struct zwlr_foreign_toplevel_manager_v1 *manager,
                              struct zwlr_foreign_toplevel_handle_v1 *handle) {
    (void)data; (void)manager;

    ToplevelEntry *e = calloc(1, sizeof(ToplevelEntry));
    if (!e) {
        g_warning("[toplevels] calloc failed");
        zwlr_foreign_toplevel_handle_v1_destroy(handle);
        return;
    }

    e->handle      = handle;
    uint32_t proxy_id = (uint32_t)wl_proxy_get_id((struct wl_proxy *)handle);
    e->committed.id = proxy_id;
    e->pending.id   = proxy_id;

    list_insert(e);
    zwlr_foreign_toplevel_handle_v1_add_listener(handle, &handle_listener, e);
}

static void manager_finished(void *data, struct zwlr_foreign_toplevel_manager_v1 *manager) {
    (void)data; (void)manager;
    g_message("[toplevels] manager finished");
    // wayland.c owns the manager proxy; we just null our reference.
    g_top.manager = NULL;
}

static const struct zwlr_foreign_toplevel_manager_v1_listener manager_listener = {
    .toplevel = manager_toplevel,
    .finished = manager_finished,
};

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

bool shell_toplevels_init(struct zwlr_foreign_toplevel_manager_v1 *manager,
                          struct wl_seat *seat) {
    if (!manager) {
        g_warning("[toplevels] foreign toplevel manager not available");
        return false;
    }
    g_top.manager = manager;
    g_top.seat    = seat;
    g_top.head    = NULL;
    g_top.count   = 0;
    zwlr_foreign_toplevel_manager_v1_add_listener(manager, &manager_listener, NULL);
    g_message("[toplevels] foreign toplevel management ready");
    return true;
}

void shell_toplevels_free(void) {
    ToplevelEntry *e = g_top.head;
    while (e) {
        ToplevelEntry *next = e->next;
        if (e->handle) zwlr_foreign_toplevel_handle_v1_destroy(e->handle);
        free(e);
        e = next;
    }
    g_top.head  = NULL;
    g_top.count = 0;
    g_top.seat  = NULL;
    // g_top.manager is not touched — wayland.c owns it.
}

uint32_t shell_toplevels_count(void) {
    return g_top.count;
}

bool shell_toplevels_get(uint32_t index, ShellToplevelInfo *out) {
    if (!out) return false;
    uint32_t i = 0;
    for (ToplevelEntry *e = g_top.head; e; e = e->next, i++) {
        if (i == index) {
            *out = e->committed;
            return true;
        }
    }
    return false;
}

bool shell_toplevels_activate(uint32_t id) {
    ToplevelEntry *e = find_by_id(id);
    if (!e || !e->handle || !g_top.seat) return false;
    zwlr_foreign_toplevel_handle_v1_activate(e->handle, g_top.seat);
    return true;
}

bool shell_toplevels_close(uint32_t id) {
    ToplevelEntry *e = find_by_id(id);
    if (!e || !e->handle) return false;
    zwlr_foreign_toplevel_handle_v1_close(e->handle);
    return true;
}

bool shell_toplevels_set_maximized(uint32_t id, bool maximized) {
    ToplevelEntry *e = find_by_id(id);
    if (!e || !e->handle) return false;
    if (maximized)
        zwlr_foreign_toplevel_handle_v1_set_maximized(e->handle);
    else
        zwlr_foreign_toplevel_handle_v1_unset_maximized(e->handle);
    return true;
}
