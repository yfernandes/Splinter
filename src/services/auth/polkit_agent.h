#pragma once
#include <stdbool.h>
#include <stdint.h>

// Initialize the polkit authentication agent: create the GObject listener and
// register it for the current Unix session.  Call once after the GLib main
// loop is ready.  Returns true on success.
bool polkit_agent_init(void);

// Tear down the listener: cancel all pending requests/sessions and unregister.
// Call before process exit.
void polkit_agent_teardown(void);

// Called by Zig to start a PolkitAgentSession for the given request (cookie).
// identity_str must be the result of polkit_identity_to_string() for the
// chosen identity.  Returns true if the session was initiated successfully.
bool polkit_agent_start_session(const char *cookie, const char *identity_str);

// Feed a response to the active PolkitAgentSession for this cookie.
// Zig is responsible for zeroing any secret buffer it passes.
void polkit_agent_session_feed(const char *cookie, const char *response);

// Cancel the request/session for this cookie and complete the polkit async op
// with a cancellation error.
void polkit_agent_cancel_request(const char *cookie);

// ---------------------------------------------------------------------------
// Zig callbacks — implemented in polkit_service.zig; called on the GLib main
// loop thread from within the C signal handlers.
// ---------------------------------------------------------------------------

// A new authentication request arrived.
//   identities_nl : '\n'-separated polkit_identity_to_string() values
//   details_kv    : '\n'-separated "key=value" pairs; "" if none
extern void zig_polkit_on_request(
    const char *cookie,
    const char *action_id,
    const char *message,
    const char *icon_name,
    const char *identities_nl,
    const char *details_kv);

// PolkitAgentSession emitted "request" — needs a password / response.
//   prompt_id : monotonically increasing per-session ID (matches polkit.respond)
//   echo      : true  → show the user's input (username-style)
//               false → hide input (password-style)
extern void zig_polkit_on_session_request(
    const char *cookie, uint32_t prompt_id, const char *text, bool echo);

// PolkitAgentSession emitted "show-info".
extern void zig_polkit_on_session_info(const char *cookie, const char *text);

// PolkitAgentSession emitted "show-error".
extern void zig_polkit_on_session_error(const char *cookie, const char *text);

// PolkitAgentSession emitted "completed".
extern void zig_polkit_on_session_completed(const char *cookie, bool gained_authorization);

// The GCancellable supplied by polkit fired (polkit daemon cancelled the request).
extern void zig_polkit_on_request_cancelled(const char *cookie);
