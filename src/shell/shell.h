#pragma once
#include <stddef.h>
#include <stdint.h>

// Opaque entry point — hides all GTK/GLib types from Zig's translate-c.
// GTK4's headers use _Pragma() inside macro expansions which Zig 0.16's
// translate-c cannot handle; all GTK/GLib/WebKit interaction lives behind
// translate-c-safe headers and C helpers in the relevant source modules.
void shell_run(void);

typedef void (*shell_inbound_fn)(const char *json, void *user);
void shell_set_inbound_handler(shell_inbound_fn fn, void *user);
void shell_post_to_webview(const char *json);

// Set the bundle root path before shell_run(). Called from Zig after config loads.
void shell_set_bundle_root(const char *path);

// Schedule a WebView reload on the GLib main loop. Thread-safe; may be called
// from any thread (e.g. the dev file-watcher thread).
void shell_schedule_reload(void);

// --- Surface creation (M02-T04) ---

// Integer layer constants — values match GtkLayerShellLayer enum order.
#define SHELL_LAYER_BACKGROUND 0
#define SHELL_LAYER_BOTTOM     1
#define SHELL_LAYER_TOP        2
#define SHELL_LAYER_OVERLAY    3

// Integer keyboard mode constants — values match GtkLayerShellKeyboardMode enum order.
#define SHELL_KEYBOARD_MODE_NONE      0
#define SHELL_KEYBOARD_MODE_EXCLUSIVE 1
#define SHELL_KEYBOARD_MODE_ON_DEMAND 2

// Plain-C spec passed across the seam for surface creation.
// No GTK/GLib types here — Zig owns the policy, C resolves monitor_id to GdkMonitor.
typedef struct {
    const char *namespace_name; // layer-shell namespace string
    const char *entry_uri;      // full URI, e.g. "app://local/bar.html?monitor=DP-1&role=bar"
    int         monitor_id;     // opaque id from zig_shell_monitor_added; -1 = compositor default
    int         width;          // 0 = compositor-stretched between anchors
    int         height;
    int         layer;          // SHELL_LAYER_* constant
    int         anchor_left;
    int         anchor_right;
    int         anchor_top;
    int         anchor_bottom;
    int         exclusive_zone; // pixels; 0 = none
    int         keyboard_mode;  // SHELL_KEYBOARD_MODE_* constant
    int         passthrough_input; // 1 = set empty wl_region so pointer events pass through
    int         transparent_surface; // 1 = make GTK window + WebView backgrounds transparent
    int         low_memory_webkit; // 1 = disable browser caches/media subsystems not used by shell UI
    int         input_region_x; // rectangular input region; ignored when width/height <= 0
    int         input_region_y;
    int         input_region_width;
    int         input_region_height;
} ShellSurfaceSpec;

// Create a GTK layer-shell window with a WebView.
// Returns an opaque handle (the GtkWindow*); NULL on failure.
// Must be called from the GLib main thread.
void *shell_create_surface(const ShellSurfaceSpec *spec);

// Destroy a surface by handle returned from shell_create_surface.
void shell_destroy_surface(void *handle);

// Change the exclusive zone of an existing layer-shell surface at runtime.
// Wraps gtk_layer_set_exclusive_zone(). Must be called from the GLib main thread.
void shell_set_exclusive_zone(void *handle, int zone);

// Set an empty Wayland input region on a surface so pointer events pass through.
// Must be called after the surface is realized (wl_surface is valid).
void shell_set_input_region_empty(void *handle);

// Set a rectangular Wayland input region on a surface. Pointer events outside
// the rectangle pass through to windows beneath. Must be called after realize.
void shell_set_input_region_rect(void *handle, int x, int y, int width, int height);

// --- Edge reservation (strut) ---
//
// A strut is a thin, transparent, input-passthrough layer-shell window whose
// only purpose is to claim an exclusive zone from a screen edge. It carries no
// WebView — the main overlay surface continues to render full-screen content.
//
// edge: 0=left, 1=right, 2=top, 3=bottom
// pixels: reservation width/height in logical px (must be > 0)
// monitor_id: opaque id from zig_shell_monitor_added; -1 = compositor default
//
// Returns an opaque handle (GtkWindow*) or NULL on failure.
// Must be called from the GLib main thread.
void *shell_create_strut(int edge, int pixels, int monitor_id);
void shell_destroy_strut(void *handle);

// --- Popup surface (M12-T01) ---

// Called when the popup window is closed by the compositor or user.
typedef void (*shell_popup_destroy_fn)(void *userdata);

// Create a plain GtkApplicationWindow (no layer shell) with a WebView.
// The compositor treats this as a floating XDG toplevel — moveable and resizable.
// on_destroy is called (from the GLib main thread) when the window is closed.
// Returns an opaque handle (GtkWindow*); NULL on failure.
void *shell_create_popup(const char *uri, int width, int height, shell_popup_destroy_fn on_destroy, void *userdata);

// Bring a window to the foreground. Wraps gtk_window_present.
void shell_focus_window(void *handle);

// Enumerate existing monitors and connect monitor-added/removed signals.
// For each existing monitor, calls zig_shell_monitor_added.
// Must be called from on_activate (GLib main thread, after GDK is initialised).
void shell_output_manager_init(void);

// Schedule fn(ctx) on the GLib main loop from any thread (thread-safe).
// Returns immediately; fn is invoked on the main loop when the loop is idle.
// Used by service-module background threads to marshal work onto the main thread.
typedef void (*shell_idle_fn)(void *ctx);
void shell_schedule_idle(shell_idle_fn fn, void *ctx);

// Schedule a repeating GLib timer on the main loop.
// fn is called every interval_ms milliseconds with user_data.
// fn must return 1 (G_SOURCE_CONTINUE) to keep firing or 0 (G_SOURCE_REMOVE) to stop.
// Returns a GLib source id (non-zero) suitable for shell_timer_remove; 0 on failure.
// Must be called from the GLib main thread.
typedef int (*shell_timer_fn)(void *user_data);
uint32_t shell_timer_add(unsigned int interval_ms, shell_timer_fn fn, void *user_data);
void     shell_timer_remove(uint32_t source_id);

// Register an fd for read (or HUP/ERR) readiness on the GLib main loop.
// fn(fd, user_data) is called when data is available; return 1 to keep watching, 0 to stop.
// Returns a GLib source id suitable for shell_fd_remove; 0 on failure.
// Must be called from the GLib main thread.
typedef int (*shell_fd_fn)(int fd, void *user_data);
uint32_t shell_fd_add(int fd, shell_fd_fn fn, void *user_data);
void     shell_fd_remove(uint32_t source_id);

// Implemented by Zig. C/GLib log forwarding calls this narrow ABI instead of
// exposing GTK/GLib headers to Zig.
void zig_shell_log_from_c(int level, const char *scope, const char *message);

// Implemented by Zig. Called by C's app:// URI scheme handler.
// Returns 0 on success; *out_bytes is page_allocator-owned — call
// zig_shell_free_asset(ptr, len) to release it, NOT libc free().
// Returns non-zero on error (file not found, path traversal, etc.).
int zig_shell_resolve_asset(
    const char *bundle_root,
    const char *uri_path,
    char **out_bytes,
    size_t *out_len,
    const char **out_mime
);
void zig_shell_free_asset(unsigned char *ptr, size_t len);

// Implemented by Zig. Called when a GdkMonitor is connected/disconnected.
// C assigns stable integer ids; connector is the Wayland connector name (e.g. "DP-1").
// Geometry is in logical pixels; scale is an integer factor cast to double.
void zig_shell_monitor_added(int id, const char *connector,
                              int x, int y, int w, int h, double scale);
void zig_shell_monitor_removed(int id);
