# M00 — Foundation

> Turn the single-file C POC into the real project skeleton: the `main.zig → shell.c` seam,
> a build system that survives growth, and the cross-cutting plumbing (config, logging)
> every later module will lean on. No user-visible features — this is the spine everything
> bolts onto.

## Goal

A Zig-owned daemon that boots GTK4 through a thin C shim, loads a config file, logs
structured output, and presents the existing bar. The POC's behaviour is preserved; the
*shape* of the codebase becomes the target architecture.

## Scope

- Flip entry point: `main.c` → `main.zig` (Zig owns `main`, calls into the C shim).
- Restructure the build so adding `.c` and `.zig` files is trivial and the `zig cc` link
  line is generated, not hand-maintained.
- Establish a source tree convention (`src/core/`, `src/services/`, `src/shell/`, `shell/`).
- Config loading (path resolution + parse) and a logging facility.

## Out of scope

- The IPC bridge (M01), any service module (M03+), any new surface behaviour.

## Decisions

- **Seam direction:** Zig is the application; C is a library it calls. `main.zig` →
  `shell_run()` (and later, finer-grained `shell_*` calls). See architecture memory.
- **Build driver:** keep `zig cc` via `addSystemCommand` (translate-c can't eat GTK
  headers; `build-exe` hits the GCC 16 `.sframe` relocation bug). Generate the file list
  and pkg-config flags rather than hardcoding a single command string.
- **Libraries welcome:** support Zig package dependencies (`build.zig.zon`) from the start —
  later milestones pull in vetted libs (YAML, possibly `ziglua`/`zig-wayland`). `@cImport` is
  fine on translate-c-clean headers; the GTK-header restriction is technical, not stylistic.

## Exit criteria

- [ ] `zig build run` launches the bar, identical to the POC, with `main` in Zig.
- [ ] Adding a new `.zig` core file or `.c` shim file needs no edits to the link command.
- [ ] A YAML config file is read from `$XDG_CONFIG_HOME/zig-shell/config.yaml` into a typed
      Zig struct.
- [x] Log output is leveled and timestamped; verbosity is configurable.

## Tasks

- [x] M00-T01 — Restructure source tree & build system
- [x] M00-T02 — Flip entry point to `main.zig` over the C seam
- [x] M00-T03 — Config discovery & parsing
- [x] M00-T04 — Logging facility
