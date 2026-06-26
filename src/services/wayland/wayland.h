#pragma once
// Wayland protocol foundation — opaque C API, safe to @cImport from Zig.
//
// This module piggy-backs on GDK's existing Wayland connection rather than
// opening a second wl_display.  It attaches a wl_registry listener to GDK's
// wl_display and binds extra globals (those not owned by GTK) on behalf of
// the protocol service modules in M08.
//
// Threading: must be called from the GLib main-loop thread (after GTK init).
// The Wayland fd is already in GTK's GLib event loop, so no extra dispatch
// is needed — events are delivered naturally on each GLib iteration.
//
// How to add a new protocol
// -------------------------
// 1. Drop its XML file into protocols/.
// 2. Run `scripts/gen-wayland-protocols.sh` to regenerate src/services/wayland/generated/.
// 3. In wayland.c: bind the new global in registry_global_cb and add a getter.
// 4. Expose a typed accessor in this header (e.g. shell_wayland_get_ext_idle_notifier).

#include <stdint.h>

// Forward-declare raw wayland types — callers that need the typed global
// pointers must include the matching generated client-protocol header too.
struct wl_display;
struct wl_seat;

// Opaque context for the Wayland foundation.
typedef struct ShellWaylandCtx ShellWaylandCtx;

// Callback fired for every global advertised by the compositor's registry.
// name_str — interface name string (e.g. "ext_idle_notifier_v1")
// version  — max version the compositor supports
// user     — the pointer passed to shell_wayland_init
typedef void (*ShellWaylandGlobalFn)(
    const char *name_str,
    uint32_t    version,
    void       *user
);

// Called from shell.c's on_activate (after GTK/GDK are fully initialised).
// Attaches a wl_registry listener to GDK's wl_display and issues a synchronous
// roundtrip to enumerate all compositor-advertised globals.  Stores the context
// in a module-global; subsequent accessors below draw from it.  No-op if not
// running under Wayland.
void shell_wayland_on_activate(ShellWaylandGlobalFn on_global, void *user);

// Return the module-level ctx (NULL until on_activate has fired).
ShellWaylandCtx *shell_wayland_get_ctx(void);

// Release all bound Wayland objects.  Called from shell.c's shutdown path.
void shell_wayland_free(ShellWaylandCtx *ctx);

// ---------------------------------------------------------------------------
// Accessors for bound protocol globals.
// Returns NULL if the compositor did not advertise the global.
// ---------------------------------------------------------------------------

struct wl_seat              *shell_wayland_get_seat(ShellWaylandCtx *ctx);
struct wl_shm               *shell_wayland_get_shm(ShellWaylandCtx *ctx);
struct ext_session_lock_manager_v1     *shell_wayland_get_session_lock_manager(ShellWaylandCtx *ctx);
struct ext_idle_notifier_v1            *shell_wayland_get_idle_notifier(ShellWaylandCtx *ctx);
struct zwlr_foreign_toplevel_manager_v1 *shell_wayland_get_toplevel_manager(ShellWaylandCtx *ctx);
struct zwlr_screencopy_manager_v1      *shell_wayland_get_screencopy_manager(ShellWaylandCtx *ctx);
struct zwp_idle_inhibit_manager_v1     *shell_wayland_get_idle_inhibit_manager(ShellWaylandCtx *ctx);
struct wl_surface                      *shell_wayland_get_inhibitor_surface(ShellWaylandCtx *ctx);
