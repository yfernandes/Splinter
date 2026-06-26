#pragma once
// Idle inhibitor C helper — opaque API, safe to @cImport from Zig.
//
// Drives zwp-idle-inhibit-unstable-v1 on GDK's Wayland connection.
// Creating the inhibitor object blocks compositor idle (dim/lock/DPMS)
// until the object is destroyed.
//
// Thread: must be called from the GLib main-loop thread.

#include <stdbool.h>
#include <stdint.h>

struct zwp_idle_inhibit_manager_v1;
struct wl_surface;

// Initialise with a bound inhibit manager and an anchor surface.
// Returns false if either pointer is NULL (protocol not available).
bool shell_inhibitor_init(struct zwp_idle_inhibit_manager_v1 *manager,
                          struct wl_surface                  *surface);

// Create the inhibitor object — idle is blocked from this point.
// No-op if already enabled. Returns false if not initialised or creation fails.
bool shell_inhibitor_enable(void);

// Destroy the inhibitor object — idle unblocked.
// No-op if already disabled.
void shell_inhibitor_disable(void);

// Returns true when the inhibitor object is currently active.
bool shell_inhibitor_is_enabled(void);

// Release all resources. Called from service deinit.
void shell_inhibitor_free(void);
