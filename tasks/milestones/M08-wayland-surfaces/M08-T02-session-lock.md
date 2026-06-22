---
id: M08-T02
title: Session lock (ext-session-lock-v1)
milestone: M08
status: done
priority: P1
estimate: L
depends_on: [M08-T01, M02-T04]
tags: [wayland, sessionlock, service]
---

## Objective

Implement a secure screen lock using `ext-session-lock-v1`: cover every output with a lock
surface rendering a WebView lock screen, and only report "locked" once the compositor
confirms all surfaces are configured.

## Context

- Research §2: bind `ext_session_lock_manager_v1`, `lock()`, create a lock surface per
  `wl_output` via `get_lock_surface`, ack each `configure` (a buffer must be attached
  immediately), await `locked`, finish with `unlock_and_destroy`.
- Auth comes from M09 (PAM/greetd); this task is the surface + protocol mechanics.

## Acceptance criteria

- [ ] Bind the manager; `lock()` on command (`session.lock`).
- [ ] Create a lock surface for every output; on `configure(serial,w,h)` size the surface and
      `ack_configure`, attaching a buffer immediately (a WebView surface renders the lock UI).
- [ ] Publish `session.locked` only after the compositor fires `locked` (all surfaces ready).
- [ ] `unlock_and_destroy` on successful auth (wired to M09) → publish unlocked.
- [ ] New outputs while locked get a lock surface too (no gap to sneak behind).

## Implementation notes

- The lock surface must host a WebView (the lock UI is web tech like everything else) — this
  intersects with M02-T04's surface creation; a lock surface is a special surface role bound
  to the lock protocol rather than layer-shell.
- "Buffer attached immediately" is the classic session-lock footgun — ensure the WebView/GL
  surface produces a frame on configure or the compositor won't consider it locked.
- Keep auth out of here; expose a `session.unlock { result }` seam M09 fulfils.

## Open questions

- Can a GTK/WebKit-rendered surface be attached to a raw lock surface cleanly, or do we need
  our own EGL/SHM buffer? This is the key technical risk of the milestone — spike it early.

## References

- research §2 (session lock sequence), M08-T01 (binding), M02-T04 (surfaces), M09 (auth)
