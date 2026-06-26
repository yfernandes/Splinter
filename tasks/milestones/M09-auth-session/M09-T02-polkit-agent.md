---
id: M09-T02
title: Polkit agent
milestone: M09
status: in-progress
priority: P2
estimate: L
depends_on: [M09-T01]
tags: [auth, polkit, security, service]
---

## Objective

Register as the session's PolicyKit authentication agent so privileged actions (e.g.
`pkexec`, mounting, system settings) prompt the user through our web UI instead of a separate
dialog.

## Context

- Research §6 aux: create a subject via `polkit_unix_session_new_for_process(getpid(), …)`,
  register a GObject implementing `PolkitAgentListener`. On a request, drive a
  `PolkitAgentSession`: listen to `request`/`show-error`/`show-info`/`completed`, reply with
  `polkit_agent_session_response`.

## Acceptance criteria

- [x] Register the agent for the current session; deregister cleanly on exit.
- [x] On an auth request, publish `polkit.request { actionId, message, identities }` to the UI.
- [x] Drive the `PolkitAgentSession`; relay `request` prompts to the UI and feed back
      responses via the M09-T01 secret-handling path.
- [x] Surface `show-error`/`show-info`; resolve on `completed`.
- [x] Multiple/queued requests handled sanely.

## Implementation notes

- This is GObject-heavy (a custom `PolkitAgentListener` subclass) — the GObject subclassing
  lives beside the auth service; Zig handles the policy/relay. Reuse M09-T01's secret
  discipline for the password leg.
- The password conversation typically still goes through PAM under the hood; share the
  M09-T01 helper where possible.

## Open questions

- Whether to reuse the M09-T01 PAM helper directly or rely on polkit's own session auth.
  Polkit manages its own session auth; we mainly relay prompts/responses. Confirm the
  cleanest split during implementation.

## References

- research §6 aux (polkit listener/session), depends on M09-T01
