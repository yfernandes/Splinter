---
id: M03-T03
title: Dispatch command handler + workspaces bar widget
milestone: M03
status: done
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
- The widget is added to the M02-T03 reference bundle skeleton and runs against M02-T04
  per-monitor surfaces — the first real channel rendered in the live bar.
- zig-shell is a framework; the workspaces widget here is **reference bundle code** (in
  `shell/`), not a convention shell authors must follow. Theming and polish come in M11-T02.

## Acceptance criteria

- [x] `hyprland.dispatch` command registered: payload `{ dispatcher, args }` → issues
      `dispatch <dispatcher> <args>` on the request socket → replies ok/error.
- [x] Workspaces widget renders `hyprland.workspaces` for its own monitor, highlights the
      active one, and updates live.
- [x] Clicking a workspace sends `hyprland.dispatch { dispatcher: "workspace", args: <id> }`
      and the highlight follows.
- [x] Widget is functional; styling is intentionally minimal — polish is M11-T02.
- [x] Captured event/command fixtures added for M01 mock mode so the widget works in browser.

## Implementation notes

- Validate/whitelist dispatchers if exposing arbitrary `dispatch` feels risky; for a
  personal shell, passing through is acceptable — note the trust assumption.
- Keep the widget small; it's a reference example, not the widget pattern shell authors must
  copy. Full reference bar conventions land in M11-T02.
- This is the demo milestone — capture a short clip / screenshot for the repo README once
  it works.

## Open questions

- Per-monitor active workspace vs global active: use `hyprland.monitors`/`activeworkspace`
  scoped by the widget's monitor query param (M02-T04). Confirm against multi-monitor reality.

## References

- M01-T02/T04 (commands), M02-T03 (widget conv), M02-T04 (per-monitor), research §1 (dispatch)
