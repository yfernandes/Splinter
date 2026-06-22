# M11 — Packaging & DX

> Turn the working system into something other people can install, build on, and extend.
> This is the "make it a framework, not a demo" milestone, and it runs alongside the later
> service milestones rather than strictly after them.

## Goal

A documented config schema, a real theming story, a distribution path (daemon + SDK),
example bundles, and the docs that let a shell author build their own bar without reading
the internals.

## Context

zig-shell is a **framework**. The deliverables here are aimed at shell authors, not just
end users of a single bar. The two distributable artifacts are:
1. The **daemon binary** (`zig-shell`) — what end users install.
2. The **TypeScript SDK** (`sdk/lib/`) — what shell authors import into their own UI bundles.

## Scope

- **Config schema & docs:** finalise and document the M00-T03 config surface as services
  accrete options.
- **Theming kit:** ship the default theme as design tokens + a documented override path; a
  second example theme to prove it. Theming is CSS-first — a headline advantage over QML
  shells.
- **Channel/command reference:** generate or maintain the catalogue of bus channels and
  commands (the SDK's public API surface for shell authors).
- **SDK distribution:** publish or vendor `sdk/lib/` so shell authors can import it without
  cloning this repo (npm / JSR / vendored release tarball — decide in M11-T03).
- **Daemon distribution:** reproducible build, install layout, packaging (AUR/Nix/flake),
  runtime dependency documentation.
- **Reference bundle:** a starter shell bundle (`shell/` in this repo — bar with workspaces,
  clock, audio, battery, tray) that shell authors can fork as a starting point.

## Decisions

- **No bespoke config DSL** (master non-goal) — static config stays declarative **YAML**
  (M00-T03); dynamic needs are met by **Lua** (M10), not by inventing a config language.
- **Theming is CSS-first** (M02-T03 tokens) — the headline advantage over QML shells; treat
  the token set as a stable public API.
- **Docs/reference generate from the typed schema** (M01-T04), not hand-maintained tables.

## Exit criteria

- [ ] A shell author can find the SDK, import it, and build a working bar purely from the
      docs — without reading internal zig-shell source.
- [ ] A new end user can install the daemon, point it at the reference bundle, and get a
      working bar from the docs.
- [ ] Every bus channel/command is documented in one generated reference.
- [ ] The SDK is published/distributed in a form shell authors can import without cloning
      this repo.
- [ ] At least two themes and one complete reference bundle ship in-repo.
- [ ] A packaging recipe builds the daemon reproducibly (AUR / Nix).

## Tasks

- [x] M11-T01 — Config schema, channel/command reference & docs
- [ ] M11-T02 — Reference bundle: widgets, theming & shell author guide
- [ ] M11-T03 — Daemon packaging & SDK distribution
