---
id: M03-T02
title: State model & channels (workspaces/clients/monitors)
milestone: M03
status: done
priority: P0
estimate: M
depends_on: [M03-T01]
tags: [hyprland, ipc, state]
---

## Objective

Fold hydration snapshots and the live event stream into a coherent in-core model, and
publish it on bus channels with payload schemas the UI can rely on.

## Context

- The event stream gives *deltas*; the `j/` queries give *snapshots*. This task reconciles
  them into authoritative state and pushes reactive updates.
- First real exercise of the broker's last-value cache (M01-T02): a freshly-subscribed bar
  must get current workspaces instantly.

## Acceptance criteria

- [x] In-core models: workspaces (id, name, monitor, windows, active), clients (address,
      class, title, workspace, focus), monitors (name, geometry, active workspace).
- [x] Each relevant event mutates the model and re-publishes the affected channel.
- [x] Channels published with documented payload schemas:
      `hyprland.workspaces`, `hyprland.activeworkspace`, `hyprland.clients`,
      `hyprland.monitors`, `hyprland.activewindow`.
- [x] Last-value cache verified: subscribe after startup → immediate correct snapshot
      (broker last-value cache replays on subscribe; initial state published synchronously
      before the reader thread starts).
- [x] Payload schemas added to the channel registry (M01-T01) + TS types regenerated.
- [x] Map Hyprland monitor names to the `shell.monitors` connectors (M02-T04): both use
      the Wayland connector name as `name`; UI joins on that field.

## Implementation notes

- Decide payload granularity: publish the whole workspace list on any change (simple, fine
  at this cardinality) vs per-workspace diffs (premature). Start whole-list; the broker
  coalesces per channel anyway.
- Keep model mutation on the main thread (per M01 rule) so no locking is needed around it.
- Normalise field names to web-friendly camelCase in payloads even if Hyprland uses other
  casing — the UI shouldn't adapt to compositor quirks.

## Open questions

- Special/scratchpad workspaces and named workspaces: include with a `special` flag; confirm
  shape against a real `j/workspaces` dump.

## References

- research §1, M01-T01 (envelope/registry), M01-T02 (cache), M02-T04 (monitor mapping)
