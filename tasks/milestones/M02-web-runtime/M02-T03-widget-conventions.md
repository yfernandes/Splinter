---
id: M02-T03
title: Reference bundle skeleton & SDK developer guide
milestone: M02
status: done
priority: P1
estimate: M
depends_on: [M01-T05, M02-T01, M02-T02]
tags: [sdk, docs, reference-bundle]
---

## Objective

Two things that belong together at this stage:

1. **Reference bundle skeleton** (`shell/`): a minimal but real implementation that exercises
   the full framework stack — IPC client wired to a live channel, rendered in the WebView via
   the asset scheme, reloadable. This is what M03-T03 (walking skeleton) builds on.

2. **SDK developer guide**: documentation aimed at shell authors explaining how to use
   `ipc-client.ts` — lifecycle, channel subscription patterns, command flow, mock-mode dev
   loop. Not a "blessed widget model" — shell authors choose their own framework and patterns.
   The guide shows what's possible; the reference bundle shows one concrete implementation.

## Context

zig-shell is a **framework**. It doesn't impose a UI framework, a reactive library, or a
theming system on shell authors. The SDK (`sdk/lib/`) provides the IPC primitives; what shell
authors build on top is their choice. M02-T03 is about making that choice well-supported and
well-documented — not made for them.

The full reference bar (widgets, theming, layout) is M11-T02. This task only produces the
skeleton that proves end-to-end connectivity and gives M03-T03 something to add a widget to.

## Acceptance criteria

- [x] Reference bundle has a minimal working shell (an `index.html` that imports
      `ipc-client.ts`, subscribes to at least one channel, and renders something derived from
      that subscription — e.g. the raw workspace data as text).
- [x] Bundle works in both in-shell (via `app://`) and browser (mock mode / fixtures) without
      code changes.
- [x] SDK developer guide written (`sdk/README.md`, will move to `docs/sdk.md` in M11):
      - How to import and initialise `IpcClient`
      - `subscribe` and `command` with typed examples
      - Mock mode / fixtures for browser-dev
      - `Store` helper usage
      - How to add fixtures for a new channel
- [x] Guide is framework-agnostic: examples use vanilla TS, with a note that any framework
      (Svelte, Solid, React, web components, etc.) works fine on top.

## Implementation notes

- Keep the reference bundle skeleton minimal on purpose: one channel, one visual element.
  The goal is to prove connectivity and give M03-T03 a clean base to add the workspaces
  widget — not to build a polished bar.
- The guide should document what exists (M01-T05 API), not invent conventions. If gaps in
  the SDK surface emerge while writing docs, fix the SDK and document it.
- Theming, layout conventions, and widget patterns for the reference bundle belong in M11-T02;
  resist the temptation to establish them here.

## Open questions

- Where the SDK guide lives: `shell/README.md` is for the repo's reference bundle specifically;
  a `docs/sdk.md` or `docs/shell-authors.md` may be a better home as the project matures.
  Start in `shell/README.md`, note the intent to move in M11.

## References

- depends on M01-T05 (SDK), M02-T01 (asset delivery), M02-T02 (dev workflow)
- feeds into M03-T03 (walking skeleton), M11-T02 (full reference bundle)
