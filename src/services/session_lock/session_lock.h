#pragma once
// Session lock C helper — opaque API, safe to @cImport from Zig.
//
// Uses gtk4-layer-shell's GtkSessionLockInstance to drive ext-session-lock-v1.
// The instance is created at init time; call shell_session_lock_lock() when
// the session.lock IPC command fires.
//
// Thread: must be called from the GLib main-loop thread.

#include <stdbool.h>

// Initialise the session lock helper.  Must be called from on_activate after
// GTK is fully initialised.  lock_uri is the URI loaded in each lock surface's
// WebView (e.g. "app://local/lock.html").  No-op if the compositor does not
// support ext-session-lock-v1.
void shell_session_lock_init(const char *lock_uri);

// Request a session lock.  Returns true if the request was dispatched;
// false if the compositor does not support the protocol or if lock() fails
// immediately.  The "locked" or "failed" signal will fire asynchronously.
bool shell_session_lock_lock(void);

// Release the session lock after successful authentication.  The compositor
// fires the "unlocked" signal after the unlock is processed.  No-op if not
// currently locked.
void shell_session_lock_unlock(void);

// ---- Implemented by Zig (service.zig) ----
// Called from GLib signal callbacks on the GLib main-loop thread.
void zig_session_lock_on_locked(void);
void zig_session_lock_on_unlocked(void);
void zig_session_lock_on_failed(void);
