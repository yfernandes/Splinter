---
id: M13-T01
title: Idle Inhibitor service
milestone: M13
status: done
priority: P1
estimate: S
depends_on: [M08-T01]
tags: [wayland, idle, service, ipc]
---

## Objective

Expose a typed `idleInhibitor` channel so a UI bundle can prevent the compositor from
triggering its idle behaviour (screen dim, lock, DPMS off) while a user-defined condition
holds — e.g. a video is playing, a screen recording is active, or the user explicitly
toggles it from a quick-settings panel.

## Context

M08-T03 binds `ext-idle-notify-v1` to *receive* idle events. This task binds the
*complementary* protocol `zwp-idle-inhibit-unstable-v1` to *block* them. The two protocols
are independent; both come from the wlroots protocol tree.

Caelestia's `IdleInhibitor.qml` exposed `enabled`, `enabledSince`, and IPC commands
`isEnabled`, `toggle`, `enable`, `disable` — see `SERVICE_INTERFACE_MAP.md §IdleInhibitor`.

The Wayland protocol is in `protocols/` (already generated for M08-T01 via
`wayland-scanner`). If `zwp-idle-inhibit-unstable-v1` is not yet there, add it.

## Acceptance criteria

- [ ] `idleInhibitor.state` channel event published: `{ enabled: bool, enabledSince: i64? }`.
- [ ] IPC commands `idleInhibitor.enable`, `idleInhibitor.disable`, `idleInhibitor.toggle`
      mutate the inhibitor and re-publish state.
- [ ] `idleInhibitor.isEnabled` query command returns current state as a reply envelope.
- [ ] Creating and destroying the inhibitor object is verified with `swayidle` or
      `hypridle` — idle does not trigger while inhibited.
- [ ] Generated TypeScript types cover the channel and all four commands.

## Implementation notes

Protocol: `zwp_idle_inhibit_manager_v1` / `zwp_idle_inhibitor_v1`.

Lifecycle: bind the manager at startup (via the M08-T01 registry helper). When `enable` is
received, call `create_inhibitor(surface)` on the bar's `wl_surface`. When `disable` is
received, destroy the inhibitor object. Track the active inhibitor handle in the service
state; `toggle` checks `enabled` and calls the appropriate path.

`enabledSince` is a Unix timestamp (ms) set at inhibitor creation; cleared to `null` on
destroy.

The surface to pass to `create_inhibitor` can be any `wl_surface` owned by the daemon — the
bar surface from M02 is the natural choice. The choice of surface doesn't affect behaviour
for idle inhibition (the inhibitor is compositor-global once created).

Use the existing `zig-wayland` bindings pattern established in M08-T01 rather than calling
libwayland-client directly.

## Open questions

- Should multiple UI elements be able to independently hold an inhibit ref (ref-counted),
  or is a single boolean toggle sufficient for v1?

## References

- `protocols/` — wayland protocol XMLs
- `src/services/README.md` — service module shape
- `SERVICE_INTERFACE_MAP.md §IdleInhibitor`
- M08-T01 (registry/surface binding pattern)
- https://wayland.app/protocols/idle-inhibit-unstable-v1
