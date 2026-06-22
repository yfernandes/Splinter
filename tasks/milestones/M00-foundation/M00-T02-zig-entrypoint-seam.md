---
id: M00-T02
title: Flip entry point to main.zig over the C seam
milestone: M00
status: done
priority: P0
estimate: M
depends_on: [M00-T01]
tags: [build, infra, seam]
---

## Objective

Make Zig own `main()`. The C shim becomes a library that Zig drives, realising the intended
`main.zig → shell.c → GTK4` architecture instead of the POC's `main.c → shell.c`.

## Context

- Today `src/main.c:3` is `int main()` calling `shell_run()`. The target (architecture
  memory) is `main.zig` calling the C seam.
- The seam header `src/shell/shell.h` exposes an opaque `shell_run(void)` precisely so Zig
  never sees a GTK type — `main.zig` can `@cImport("shell.h")` safely (it has no GTK/GLib
  includes, no `_Pragma`).

## Acceptance criteria

- [x] `src/main.c` removed; `src/main.zig` is the entry point.
- [x] `main.zig` calls `shell_run()` via a translate-c'd `shell.h` (NOT via GTK headers).
- [x] The Zig object/unit links into the final binary through `zig cc` (see open question).
- [x] `zig build run` shows the same bar as the POC.
- [x] `xprop`-silent (native Wayland) and 40px exclusive zone preserved.

## Implementation notes

- Two viable link strategies — decide and record:
  1. **Zig compiles main to an object** (`zig build-obj src/main.zig`) and `zig cc` links
     that `.o` with the C objects. Clean separation; main stays pure Zig.
  2. **`zig cc` compiles everything** including a C `main` that calls a Zig-exported
     `zig_main()`. Keeps one link invocation but inverts ownership awkwardly.
  Strategy 1 matches the architecture (Zig owns `main`); prefer it unless the object ABI
  fights the `zig cc` link.
- `shell.h` is the only header `main.zig` may import. Keep it GTK-free forever.
- Future seam calls (`shell_post_to_webview`, `shell_register_handler`) will arrive in M01;
  this task only needs `shell_run`.

## Open questions

- Does `zig build-obj` output link cleanly into `zig cc`'s LLD invocation given the GCC 16
  `.sframe` issue was specifically in `crt1.o`? The crt comes from `zig cc` here, so it
  should — verify empirically and note the result in `build.zig`.

## References

- `src/main.zig`, `src/shell/shell.h`, `src/shell/shell.c`
- memory: project-architecture, feedback-build
