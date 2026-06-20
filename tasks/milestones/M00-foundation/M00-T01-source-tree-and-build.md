---
id: M00-T01
title: Restructure source tree & build system
milestone: M00
status: done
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

- [x] Source tree created (each dir carries a `README.md` describing its role):
  - `src/c/` — the C seam (`shell.c`, `shell.h`, `main.c`); only C in the tree
  - `src/core/{ipc,config,log,output,state}/` — Zig application core
  - `src/services/` — one module per subsystem (convention documented in its README)
  - `ui/{lib,widgets,themes,fixtures}/` + `index.html` — web front-end (TS)
  - `protocols/` — vendored Wayland protocol XML (M08)
  - `src/main.zig` — **reserved for M00-T02** (the entry-point flip); `src/c/main.c` is
    the temporary entry until then. T01 is tree + build only.
- [x] `build.zig` globs `src/c/*.c` for the compile list rather than naming files.
- [x] pkg-config dependency list lives in one Zig array (`gtk4`, `gtk4-layer-shell-0`,
      `webkitgtk-6.0`) and is expanded into the link line.
- [x] A `build.zig.zon` exists for Zig package dependencies (empty now; later milestones add
      YAML / `ziglua` / `zig-wayland` etc.) — so pulling a vetted lib is a one-line change.
- [x] `zig build` works and produces `zig-out/bin/zig-shell` (verified). `zig build run`
      launches the bar (unchanged from POC; not auto-run here as it needs a live compositor).
- [x] `.gitignore` covers `.zig-cache/` and `zig-out/` (already present — verified).

## Implementation notes

### Realized tree

```
src/
  c/        shell.c shell.h main.c   (+ README) — the seam, globbed by build.zig
  core/     ipc/ config/ log/ output/ state/ (.gitkeep + README) — Zig core
  services/ (README only) — per-service modules added per milestone
ui/         index.html lib/ widgets/ themes/ fixtures/ (+ README) — web front-end
protocols/  (README only) — vendored Wayland XML, filled in M08
build.zig  build.zig.zon
```

- Empty leaf dirs are kept with `.gitkeep`; every *major* dir has a `README.md`
  documenting its role so the tree is self-describing.
- `src/services/` is intentionally **not** pre-populated with empty per-service dirs;
  the module convention + the planned list live in `src/services/README.md`, and each dir
  is created when its milestone starts (avoids premature empty scaffolding).
- Build: kept the `addSystemCommand` + `zig cc` approach. C sources are the shell glob
  `src/c/*.c`; pkg names live in one Zig array joined via `std.mem.join`; `-Isrc/c` is on
  the include path. Appending a system lib (M03+: `libpipewire-0.3`, `gio-2.0`, …) is one
  entry in the `pkgs` array.
- `build.zig.zon`: name `.zig_shell`, version `0.0.0`, `minimum_zig_version` `0.16.0`,
  empty `.dependencies`. Note Zig 0.16 **requires a valid `.fingerprint`** — generate it by
  building once (Zig prints the value to use) rather than hand-guessing.
- The `main.c` → `main.zig` flip and the Zig-object-into-`zig cc`-link question belong to
  **M00-T02**; this task deliberately left `main.c` as the entry so the build stays green.

## Open questions

- ~~Glob at configure time (`std.fs`) vs. a shell glob.~~ **Resolved:** shell glob
  `src/c/*.c`. Simpler, robust across Zig versions, and the hermeticity gain of an in-Zig
  scan is negligible here. Documented in `build.zig`.

## References

- `build.zig`, `build.zig.zon`, the per-directory `README.md` files
- memory: feedback-build (zig cc rationale), project-architecture (the seam)
- M00-T02 (entry-point flip — consumes this tree)
