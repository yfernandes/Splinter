---
id: M13-T04
title: GameMode toggle service
milestone: M13
status: todo
priority: P2
estimate: S
depends_on: [M03-T01]
tags: [service, ipc, hyprland, performance]
---

## Objective

Expose a `gameMode` channel that lets the UI toggle a "game mode" preset: suppress
compositor eye-candy (animations, blur, shadows) via Hyprland config mutations, and
optionally request a performance profile from the system (Feral GameMode daemon or
power-profiles-daemon).

## Context

Caelestia's `GameMode.qml` called `setDynamicConfs()` — which batch-dispatched Hyprland
`keyword` commands to disable animations/blur/shadows — plus an
`isEnabled/toggle/enable/disable` IPC surface. The Svelte port tracks the toggle state in
`quickSettings`, but the Hyprland mutation path is still native-owned. See
`SERVICE_INTERFACE_MAP.md §GameMode`.

This is a thin task: the Hyprland dispatch infrastructure already exists (M03-T01). The
service is mostly config-driven keyword dispatch + optional D-Bus call.

## Acceptance criteria

- [ ] `gameMode.state` channel publishes `{ enabled: bool }`.
- [ ] `gameMode.enable` dispatches the configured Hyprland keyword mutations and publishes
      `enabled: true`.
- [ ] `gameMode.disable` restores previous values and publishes `enabled: false`.
- [ ] `gameMode.toggle` flips state.
- [ ] Config (`shell.lua` / YAML) specifies the keyword list: default disables animations,
      blur, and drop shadows.
- [ ] If Feral GameMode (`gamemoded`) is available (probe `gamemodrun --status`), `enable`
      also starts a client via D-Bus `com.feralinteractive.GameMode`; `disable` ends it.
- [ ] State persists across the daemon session (re-read on startup via `hyprctl getoption`).
- [ ] Generated TypeScript types cover the channel and commands.

## Implementation notes

Default Hyprland keyword mutations (configurable):
```
animations:enabled 0
decoration:blur:enabled 0
decoration:drop_shadow 0
decoration:rounding 0
```

Restore: read current values via `hyprctl getoption <keyword>` *before* applying mutations;
store them in memory. On disable, replay with saved values. Do not hardcode "restore to X"
defaults — different users have different base configs.

Feral GameMode D-Bus interface: `com.feralinteractive.GameMode` `/com/feralinteractive/GameMode`.
Methods: `RegisterGameByPID(pid)` / `UnregisterGameByPID(pid)`. Use the daemon's own PID.
Probe availability with a short-circuit D-Bus `GetNameOwner` check before calling.

## Open questions

- Should the keyword list be a first-class config schema entry, or a freeform string list?
- Is power-profiles-daemon (PPD) "performance" profile worth toggling, or is that too
  opinionated for a framework?

## References

- `SERVICE_INTERFACE_MAP.md §GameMode`
- M03-T01 (Hyprland dispatch — `hyprctl keyword / getoption`)
- M04-T01 (D-Bus helper, for GameMode daemon probe)
- `src/services/README.md`
