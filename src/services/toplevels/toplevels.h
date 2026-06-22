#pragma once
// Foreign toplevel management C helper — opaque API, safe to @cImport from Zig.
//
// Drives wlr-foreign-toplevel-management-unstable-v1.
// Accumulates per-handle state (title, app_id, state flags) and commits
// atomically on each `done` event.  Calls zig_toplevels_changed() after
// each commit or removal so Zig can republish the full list.
//
// Thread: must be called from the GLib main-loop thread.

#include <stdbool.h>
#include <stdint.h>

struct zwlr_foreign_toplevel_manager_v1;
struct wl_seat;

// Snapshot of one toplevel's committed state, safe to copy across the C/Zig seam.
typedef struct {
    uint32_t id;          // wl_proxy ID; stable for the lifetime of the handle
    char     title[256];
    char     app_id[256];
    bool     minimized;
    bool     maximized;
    bool     activated;
    bool     fullscreen;
    uint32_t parent_id;   // wl_proxy ID of the parent handle, 0 if none
} ShellToplevelInfo;

// Initialise with the bound manager global and compositor seat.
// Returns false if manager is NULL (protocol not available).
bool shell_toplevels_init(struct zwlr_foreign_toplevel_manager_v1 *manager,
                          struct wl_seat *seat);

// Destroy all tracked handles and reset state.
// Does NOT call stop/destroy on the manager — wayland.c owns that.
void shell_toplevels_free(void);

// Query the current committed toplevel list.
uint32_t shell_toplevels_count(void);
bool     shell_toplevels_get(uint32_t index, ShellToplevelInfo *out);

// Control requests.  `id` is ShellToplevelInfo.id (wl_proxy ID).
// Returns false if no handle with that id is currently tracked.
bool shell_toplevels_activate    (uint32_t id);
bool shell_toplevels_close       (uint32_t id);
bool shell_toplevels_set_maximized(uint32_t id, bool maximized);

// ---- Implemented by Zig (service.zig) ----
// Called on the GLib main-loop thread after each commit or removal.
void zig_toplevels_changed(void);
