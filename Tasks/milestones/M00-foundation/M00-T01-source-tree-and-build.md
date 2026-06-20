---
id: M00-T01
title: Restructure source tree & build system
milestone: M00
status: todo
priority: P0
estimate: M
depends_on: []
tags: [build, infra]
---

## Objective

Establish the directory layout the whole project will grow into, and make the build system
discover sources instead of listing them by hand. Today `build.zig` hardcodes
`src/main.c src/shell.c` in a single `sh -c` string; that does not scale to dozens of
modules.

## Context

- Current build: `build.zig:13` — one `addSystemCommand` running `zig cc` with an inline
  file list and `pkg-config`.
- Build constraints are non-negotiable and documented: `zig cc` only (no `build-exe`), no
  `@cImport` on GTK headers. See the build-approach memory and `build.zig:3` comment.

## Acceptance criteria

- [ ] Source tree created:
  - `src/main.zig` — entry point (Zig)
  - `src/core/` — Zig logic (ipc, state, output mgmt, services later)
  - `src/c/` — the C shim (`shell.c`, `shell.h`, future C glue)
  - `ui/` — web assets (html/css/**ts**)
- [ ] `build.zig` globs `src/c/*.c` for the compile list rather than naming files.
- [ ] pkg-config dependency list lives in one Zig array (`gtk4`, `gtk4-layer-shell-0`,
      `webkitgtk-6.0`) and is expanded into the link line.
- [ ] A `build.zig.zon` exists for Zig package dependencies (empty now; later milestones add
      YAML / `ziglua` / `zig-wayland` etc.) — so pulling a vetted lib is a one-line change.
- [ ] `zig build` and `zig build run` still work and produce `zig-out/bin/zig-shell`.
- [ ] A `.gitignore` covers `.zig-cache/` and `zig-out/` (verify current contents).

## Implementation notes

- Keep the `addSystemCommand` + `zig cc` approach. Build the command string in Zig: collect
  C files into a list, join, interpolate the pkg-config invocation.
- Zig core compilation strategy is deferred to M00-T02 (see open question there about how
  Zig objects join the `zig cc` link). For now `main.zig` may be the only Zig unit.
- Prefer generating the link command from data so M03+ can append `-lpipewire-0.3`,
  `-ldbus-1`, etc. via the dependency array.

## Open questions

- Glob at configure time in `build.zig` (Zig `std.fs`) vs. a `find` in the shell command —
  former is more hermetic; pick one and document it.

## References

- `build.zig`
- memory: feedback-build (zig cc rationale), project-architecture (the seam)
