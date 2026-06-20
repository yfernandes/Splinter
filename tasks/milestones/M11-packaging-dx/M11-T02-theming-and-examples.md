---
id: M11-T02
title: Theming kit & example UI bundle
milestone: M11
status: todo
priority: P1
estimate: M
depends_on: [M02-T03, M03-T03]
tags: [frontend, theming, examples, dx]
---

## Objective

Ship a real, themeable example bar that exercises the major services, plus a theming kit
(design tokens + override mechanism + a second theme) that demonstrates the web stack's
re-theming advantage.

## Context

- M02-T03 established design tokens and the widget pattern; M03–M07 provide the channels worth
  displaying. This packages them into something forkable and beautiful.
- Theming is the headline selling point — make it effortless and obviously powerful.

## Acceptance criteria

- [ ] An example `ui/` bar with: workspaces, clock, audio volume, battery, network/bluetooth
      indicators, system tray, and a notification surface.
- [ ] Every visual built on the M02-T03 design tokens — no hardcoded colors.
- [ ] A user theme override path (a theme file under config that overrides token values)
      documented and working.
- [ ] A second, visually distinct theme proving the token set is sufficient.
- [ ] Widgets work in M01 mock mode (fixtures) so the example runs in a browser.

## Implementation notes

- Treat the token set as a stable public contract (M11 decision); document it in M11-T01.
- Consider an `frontend-design` pass for the default theme so it reads as intentional, not
  templated (there's a skill for distinctive UI design).
- Keep it dependency-light per M02-T03 (a minimal TS typecheck/compile step is expected; no
  heavy framework toolchain).

## Open questions

- A widget gallery / kitchen-sink page for testing every widget against fixtures — nice for
  development; include if cheap.

## References

- M02-T03 (tokens/widgets), M03-T03 (workspaces widget), M05/M06/M07 (channels)
