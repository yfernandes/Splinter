#pragma once
// Screencopy C helper — opaque API, safe to @cImport from Zig.
//
// Drives wlr-screencopy-unstable-v1 to capture output contents.
// Capture is asynchronous: shell_screencopy_capture returns a request_id
// immediately; zig_screencopy_on_done fires on the GLib main-loop thread
// when the frame is ready or has failed.
//
// Thread: must be called from the GLib main-loop thread.

#include <stdbool.h>
#include <stdint.h>

struct zwlr_screencopy_manager_v1;
struct wl_shm;

// Initialise with the bound screencopy manager and the core wl_shm global.
// Returns false if either pointer is NULL (protocol not available).
bool shell_screencopy_init(struct zwlr_screencopy_manager_v1 *manager,
                            struct wl_shm *shm);

// Start an async capture.  monitor_id is the Zig output-manager id
// (from zig_shell_monitor_added).  overlay_cursor: 1 to composite the
// cursor, 0 to omit.  output_path: destination PNG file path.
// Returns a non-zero request_id on success, 0 on failure (bad monitor,
// too many concurrent captures, protocol error, etc.).
uint32_t shell_screencopy_capture(int monitor_id, int overlay_cursor,
                                   const char *output_path);

// Destroy all in-flight frames and reset state.
void shell_screencopy_free(void);

// ---- Implemented by Zig (service.zig) ----
// Called on the GLib main-loop thread when a capture finishes.
// path is the output_path passed to shell_screencopy_capture (only valid
// when ok == true); callers must not retain it past this call.
void zig_screencopy_on_done(uint32_t request_id, bool ok, const char *path);
