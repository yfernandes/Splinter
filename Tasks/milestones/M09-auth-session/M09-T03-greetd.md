---
id: M09-T03
title: greetd greeter client
milestone: M09
status: todo
priority: P2
estimate: M
depends_on: [M01-T02]
tags: [auth, greetd, session, service]
---

## Objective

Speak the greetd protocol so the shell can act as a login greeter: select a user,
authenticate, and start a desktop session (e.g. Hyprland) — reusing the same web UI stack as
the rest of the shell.

## Context

- Research §6 aux: connect to `GREETD_SOCK`; messages are a 32-bit little-endian length
  prefix + JSON. `create_session` → `auth_message` (e.g. secret) → `post_auth_message_response`
  → `start_session { cmd, env }`.

## Acceptance criteria

- [ ] Connect to `GREETD_SOCK`; framed length-prefixed JSON read/write.
- [ ] `create_session { username }`; handle `auth_message` (relay prompt to UI).
- [ ] `post_auth_message_response { response }` from the UI (secret-handled per M09-T01).
- [ ] On success, `start_session { cmd, env }` to launch the compositor.
- [ ] Errors (`auth_error`) surfaced; retry path works.
- [ ] Channels/commands: `greetd.state`, `greetd.authenticate`, `greetd.start`.

## Implementation notes

- This runs in a *different deployment mode* (as the greeter, before a session exists) than
  the in-session shell — note that the output manager (M02-T04) and config may need a greeter
  profile. Keep it a distinct entry/mode.
- Framing is trivial but get endianness right (LE length prefix).
- Pure Zig sockets + JSON; no D-Bus, no Wayland-protocol work beyond running the bar UI.

## Open questions

- Share one binary with a `--greeter` mode vs a separate build. Lean one binary, mode flag.

## References

- research §6 aux (greetd protocol), M01-T02
