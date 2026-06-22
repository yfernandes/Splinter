#pragma once
// Idle notify C helper — opaque API, safe to @cImport from Zig.
//
// Drives ext-idle-notify-v1 on GDK's Wayland connection.
// Each registered timeout creates one ext_idle_notification_v1.
// Callbacks fire zig_idle_on_idled / zig_idle_on_resumed with the
// matching timeout_ms so Zig can publish per-timeout idle.state events.
//
// Thread: must be called from the GLib main-loop thread.

#include <stdbool.h>
#include <stdint.h>

struct ext_idle_notifier_v1;
struct wl_seat;

// Initialise with a bound notifier global and the compositor seat.
// Returns false if either pointer is NULL (protocol not available).
bool shell_idle_init(struct ext_idle_notifier_v1 *notifier, struct wl_seat *seat);

// Register one timeout (milliseconds). Creates an ext_idle_notification_v1.
// May be called multiple times for different timeout values.
// Returns false if not initialised or the proxy creation fails.
bool shell_idle_add_timeout(uint32_t timeout_ms);

// Destroy all notification objects and reset state.
void shell_idle_free(void);

// ---- Implemented by Zig (service.zig) ----
void zig_idle_on_idled(uint32_t timeout_ms);
void zig_idle_on_resumed(uint32_t timeout_ms);
