# M09 — Auth & Session

> The sensitive milestone: authenticating the user. A polkit agent (authorize privileged
> actions), greetd integration (login greeter), and a PAM helper (unlock / authenticate).
> Security correctness matters more than feature breadth here.

## Goal

Authenticate the user for unlocking (pairs with M08-T02 session lock), authorize privileged
operations via a polkit agent, and optionally serve as a greetd login greeter — all driven
by web-tech UIs over the bus, with credentials handled safely.

## Scope

- **PAM helper:** a forked subprocess running blocking PAM, talking to the core over pipes —
  so authentication never blocks the main loop.
- **Polkit agent:** register a `PolkitAgentListener`, drive interactive auth sessions.
- **greetd:** length-prefixed JSON socket client to create sessions and start a compositor.

## Decisions

- **PAM in a forked subprocess** over pipes (research §6 aux), never inline — blocking PAM on
  the GTK main loop would freeze the shell; fork isolates it.
- **Credentials never touch the WebView's JS as plaintext at rest** — the password travels
  UI→core as a one-shot command and is handed straight to PAM/greetd; not logged, not cached,
  zeroed after use. (Security-review this milestone.)
- **Polkit via `polkit-agent-1`/`polkit-gobject-1`** (research §6 aux); session via greetd's
  `GREETD_SOCK` protocol.

## Exit criteria

- [ ] Locking (M08-T02) can be unlocked by entering the password (PAM verifies).
- [ ] A `pkexec`/privileged action triggers our agent and can be authorized from the UI.
- [ ] (Optional) greetd: select user, authenticate, start Hyprland.

## Tasks

- [ ] M09-T01 — PAM subprocess helper
- [ ] M09-T02 — Polkit agent
- [x] M09-T03 — greetd greeter client
