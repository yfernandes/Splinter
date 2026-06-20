# M11 — Packaging & DX

> Turn the working system into something other people can install, theme, and extend. This
> is the "make it a project, not a demo" milestone, and it runs alongside the later service
> milestones rather than strictly after them.

## Goal

A documented config schema, a real theming story, a distribution path (build artifacts /
packaging), example configs/themes, and the docs that let someone else build a bar.

## Scope

- **Config schema & docs:** finalise and document the M00-T03 config surface as services
  accrete options.
- **Theming kit:** ship the default theme as design tokens + a documented override path; a
  second example theme to prove it.
- **Channel/command reference:** generate or maintain the catalogue of bus channels and
  commands (the UI author's API).
- **Distribution:** reproducible build, install layout, packaging (AUR/Nix/flake), runtime
  dependency documentation.
- **Examples:** a starter `ui/` (bar with workspaces, clock, audio, battery, tray) others
  can fork.

## Decisions

- **No bespoke config DSL** (master non-goal) — static config stays declarative **YAML**
  (M00-T03); dynamic needs are met by **Lua** (M10), not by inventing a config language.
- **Theming is CSS-first** (M02-T03 tokens) — the headline advantage over QML shells; treat
  the token set as a stable public API.
- **Docs/reference generate from the typed schema** (M01-T04), not hand-maintained tables.

## Exit criteria

- [ ] A new user can install, drop in a config + theme, and get a working bar from the docs.
- [ ] Every bus channel/command is documented in one reference.
- [ ] At least two themes and one complete example bar ship in-repo.
- [ ] A packaging recipe builds the daemon + bundles `ui/` reproducibly.

## Tasks

- [ ] M11-T01 — Config schema, channel/command reference & docs
- [ ] M11-T02 — Theming kit & example UI bundle
- [ ] M11-T03 — Packaging & distribution
