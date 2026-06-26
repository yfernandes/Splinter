// Wayland protocol foundation service (M08-T01).
//
// The actual init happens in C: shell.c's on_activate calls
// shell_wayland_on_activate(), which attaches our wl_registry listener to
// GDK's wl_display, issues a roundtrip, and binds all M08 protocol globals.
//
// This Zig module exposes typed accessors for sibling service modules
// (M08-T02 session-lock, M08-T03 idle/toplevel, M08-T04 screencopy).
// Accessors return null until on_activate has fired (safe to call early).
//
// No wl_* types cross the Zig/C boundary — callers receive opaque *anyopaque
// and cast in their own C helpers (same pattern as PipeWire / D-Bus seams).

const c = @cImport(@cInclude("wayland.h"));

pub fn seat() ?*anyopaque {
    return c.shell_wayland_get_seat(c.shell_wayland_get_ctx());
}

pub fn shm() ?*anyopaque {
    return c.shell_wayland_get_shm(c.shell_wayland_get_ctx());
}

pub fn sessionLockManager() ?*anyopaque {
    return c.shell_wayland_get_session_lock_manager(c.shell_wayland_get_ctx());
}

pub fn idleNotifier() ?*anyopaque {
    return c.shell_wayland_get_idle_notifier(c.shell_wayland_get_ctx());
}

pub fn toplevelManager() ?*anyopaque {
    return c.shell_wayland_get_toplevel_manager(c.shell_wayland_get_ctx());
}

pub fn screencopyManager() ?*anyopaque {
    return c.shell_wayland_get_screencopy_manager(c.shell_wayland_get_ctx());
}

pub fn idleInhibitManager() ?*anyopaque {
    return c.shell_wayland_get_idle_inhibit_manager(c.shell_wayland_get_ctx());
}

pub fn inhibitorSurface() ?*anyopaque {
    return c.shell_wayland_get_inhibitor_surface(c.shell_wayland_get_ctx());
}
