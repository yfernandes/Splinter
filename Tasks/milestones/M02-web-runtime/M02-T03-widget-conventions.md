---
id: M02-T03
title: Widget & state conventions + theming
milestone: M02
status: todo
priority: P1
estimate: M
depends_on: [M01-T05]
tags: [frontend, conventions]
---

## Objective

Define the blessed pattern for authoring a widget: how it subscribes to channels, holds
state, renders, and is themed. This is the front-end analogue of QuickShell's QML component
model — without it, every widget reinvents wiring.

## Context

- M01-T05 ships raw `subscribe`/`command` + a minimal store. This task turns that into an
  opinionated, documented authoring model so M03+ UI work is uniform.
- Theming matters: the web stack's biggest selling point is CSS. Make theming first-class.

## Acceptance criteria

- [ ] A documented widget pattern: input channels → local reactive state → render, with one
      reference widget (e.g. a clock or the workspaces widget skeleton) implementing it.
- [ ] A small reactive store/signal helper (or an explicit choice to adopt a tiny library —
      see open question) wrapping M01 subscriptions.
- [ ] Theming convention: CSS custom properties (design tokens) for color/spacing/font, with
      a default theme and a documented override path (user theme file under config).
- [ ] Layout convention for a bar: how widgets declare left/center/right placement.
- [ ] Authoring docs in `ui/README.md` with a "write your first widget" walkthrough.

## Implementation notes

- Keep dependencies minimal and CDN-free (assets are served locally). A ~1KB signals helper
  or web components are both fine; avoid a heavy framework/build step for the shipped bundle.
- Design tokens as CSS variables let users re-theme without touching JS — lean into that as
  the headline feature.
- The reference widget should consume a *real* channel once M03 lands; until then, mock
  fixtures.

## Open questions

- Vanilla + tiny signals lib vs Lit/web-components vs a full framework. Bias: vanilla +
  web components + a minimal signals helper — native and theme-friendly. Note: the IPC layer
  is TypeScript (M01-T05), so a **minimal** TS typecheck/compile step exists regardless; keep
  it light (tsc/esbuild, no heavy framework toolchain). Decide and record — it's a hard-to-
  reverse convention.

## References

- depends on M01-T05
- QuickShell QML component model (analogy only)
