---
id: M11-T02
title: Reference bundle: widgets, theming & shell author guide
milestone: M11
status: todo
priority: P1
estimate: L
depends_on: [M02-T03, M03-T03, M05-T01, M06-T01, M07-T01]
tags: [frontend, theming, examples, dx, sdk]
---

## Objective

Ship a polished, forkable reference bundle (`shell/`) that demonstrates what zig-shell can do:
a full bar exercising the major service channels, a CSS design token theming system, and the
documentation that makes it the obvious starting point for new shell authors. This task
finalises the frontend story that M02-T03 deliberately deferred.

## Context

zig-shell is a **framework**. The reference bundle is our showpiece and the template shell
authors fork. It must:
- Work beautifully out of the box (the headline demo)
- Be easy to reskin with CSS variables (the headline advantage over QML shells)
- Be clearly structured so shell authors can understand, fork, and adapt it

M02-T03 intentionally left widget conventions, theming, and layout open — those choices
belong to shell authors, and the reference bundle is the place to make *one* set of concrete
choices that others can copy or ignore. M11-T02 is where those decisions land.

## Acceptance criteria

- [ ] Reference bundle contains: workspaces, clock, audio volume, battery, network/bluetooth
      indicators, system tray, and a notification surface — all wired to live channels.
- [ ] All visuals use CSS custom properties (design tokens) for color, spacing, and font —
      no hardcoded values.
- [ ] A default theme ships with the bundle; a second visually distinct theme proves the
      token set is complete.
- [ ] A user theme override path works: shell author drops a theme file in their config
      directory and token values are overridden.
- [ ] Layout convention for the reference bundle (left/center/right regions) is documented
      and implemented — clearly labelled as one approach, not a framework mandate.
- [ ] Every widget works in M01 mock mode (fixtures) so the reference bundle runs in a
      browser with no daemon.
- [ ] A "fork this bundle" guide explains the structure, theming, and how to add a widget —
      aimed at someone starting their own shell.

## Implementation notes

- The token set becomes a **stable public contract** once published (document it in M11-T01).
  Design it deliberately; it's harder to remove tokens than add them.
- Consider a `frontend-design` skill pass for the default theme — this is the public face
  of the framework; it should look intentional.
- Keep the bundle dependency-light: the IPC SDK is the only required dep; framework choice
  (vanilla TS, Svelte, Solid, web components…) is left to the shell author. The reference
  bundle should demonstrate that vanilla TS + the IPC SDK is already productive, while noting
  any framework works.
- The widget structure here is a recommendation to fork from, not a framework API. Document
  it as such.

## Open questions

- Whether to include a widget gallery / kitchen-sink page for testing against fixtures — nice
  for development; include if it doesn't bloat the bundle.
- Whether the reference bundle's choice of reactive library (if any) should be documented as
  a recommendation or left entirely unchosen. Lean: show vanilla + `Store` from the SDK;
  mention Svelte/Solid as popular alternatives in the guide.

## References

- M02-T03 (reference skeleton to build on), M03-T03 (workspaces widget to polish)
- M05/M06/M07 (channels to wire up), M11-T01 (docs to cross-link)
