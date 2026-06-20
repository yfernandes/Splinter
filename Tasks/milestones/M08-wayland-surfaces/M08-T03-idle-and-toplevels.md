---
id: M08-T03
title: Idle notify + foreign-toplevel management
milestone: M08
status: todo
priority: P2
estimate: M
depends_on: [M08-T01]
tags: [wayland, idle, toplevels, service]
---

## Objective

Two smaller protocol bindings on the bus: idle/resume notifications (for auto-lock,
dimming), and a compositor-agnostic window list (foreign-toplevel) for taskbars on non-
Hyprland setups.

## Context

- Research §2: `ext-idle-notify-v1` — bind `ext_idle_notifier_v1`,
  `get_idle_notification(timeout, seat)`, listen `idled`/`resumed`.
  `wlr-foreign-toplevel-management-unstable-v1` — bind manager, receive handles via
  `toplevel`, track `title`/`app_id`/`state`/`output`, commit on `done`, control via
  `activate`/`close`/`set_maximized`.

## Acceptance criteria

- [ ] Idle: create idle notifications for configurable timeouts; publish `idle.state`
      (`{ idle, sinceTimeout }`) on `idled`/`resumed`.
- [ ] Foreign-toplevel: track handles, accumulate per-handle props, commit on `done`;
      publish `toplevels.list`.
- [ ] Commands: `toplevels.activate`, `toplevels.close`, `toplevels.setMaximized`.
- [ ] Multiple idle timeouts can coexist (e.g. dim at 60s, lock at 300s).

## Implementation notes

- Idle is the trigger source for M08-T02 auto-lock — keep them decoupled via the bus (a UI or
  the core policy listens to `idle.state` and issues `session.lock`).
- Foreign-toplevel overlaps Hyprland `clients` (M03-T02). On Hyprland either works; document
  that this is the portable path and Hyprland's may carry richer data.

## Open questions

- Auto-lock policy (idle→lock) location: core policy module vs configurable in the UI. Lean
  config-driven core policy so it works even if no bar is up. Defer the policy itself.

## References

- research §2 (idle-notify, foreign-toplevel), M08-T01, relates to M03-T02
