---
id: M03-T03
title: Dispatch command handler + workspaces bar widget
milestone: M03
status: todo
priority: P0
estimate: M
depends_on: [M03-T02, M02-T03, M02-T04]
tags: [hyprland, frontend, skeleton]
---

## Objective

Close the loop: let the UI command Hyprland (switch workspace, focus, exec) via the bus, and
ship a real workspaces widget in the bar. Completing this is the **walking skeleton** — live
desktop state on screen and clickable control, end to end.

## Context

- Command path exercises M01-T02 `registerCommand` and M01-T05 `command()`.
- The widget exercises M02-T03 conventions and M02-T04 per-monitor surfaces against a real
  channel for the first time.

## Acceptance criteria

- [ ] `hyprland.dispatch` command registered: payload `{ dispatcher, args }` → issues
      `dispatch <dispatcher> <args>` on the request socket → replies ok/error.
- [ ] Workspaces widget renders `hyprland.workspaces` for its own monitor, highlights the
      active one, and updates live.
- [ ] Clicking a workspace sends `hyprland.dispatch { dispatcher: "workspace", args: <id> }`
      and the highlight follows.
- [ ] Widget themed via the M02-T03 design tokens (no hardcoded colors).
- [ ] Captured event/command fixtures added for M01 mock mode so the widget works in browser.

## Implementation notes

- Validate/whitelist dispatchers if exposing arbitrary `dispatch` feels risky; for a
  single-user shell, passing through is acceptable — note the trust assumption.
- Keep the widget small and idiomatic per M02-T03; it's the reference other widgets copy.
- This is the demo milestone — capture a short clip / screenshot for the repo README once
  it works.

## Open questions

- Per-monitor active workspace vs global active: use `hyprland.monitors`/`activeworkspace`
  scoped by the widget's monitor query param (M02-T04). Confirm against multi-monitor reality.

## References

- M01-T02/T04 (commands), M02-T03 (widget conv), M02-T04 (per-monitor), research §1 (dispatch)
