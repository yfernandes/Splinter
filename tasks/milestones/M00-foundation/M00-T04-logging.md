---
id: M00-T04
title: Logging facility
milestone: M00
status: done
priority: P1
estimate: S
depends_on: [M00-T02]
tags: [logging, core]
---

## Objective

A leveled, timestamped logging facility used uniformly across the Zig core and surfaced
from the C shim, so that diagnosing a misbehaving service (PipeWire, D-Bus, sockets) is
tractable. Verbosity is config-driven.

## Acceptance criteria

- [x] Levels: `err`, `warn`, `info`, `debug`. Compile- or runtime-gated by config log level.
- [x] Each line carries timestamp, level, and a scope/module tag (e.g. `[hyprland]`).
- [x] A scoped-logger helper so each service module logs under its own tag.
- [x] The C shim can emit into the same stream (a `shell_log(level, msg)` seam fn or a
      GLib log handler redirect), so GTK/WebKit warnings aren't lost.
- [x] Writes to stderr; honors `NO_COLOR`.

## Implementation notes

- Wrap `std.log` with a custom `logFn` for formatting; use `std.log.scoped(.hyprland)` per
  module — that gives the per-tag scoping for free.
- For the C side: install a GLib log handler (`g_log_set_handler` / `g_log_set_writer_func`)
  in `shell.c` that forwards to a Zig-exported logging callback, OR simplest: just let GLib
  log to stderr and document the format difference. Prefer the unified path if cheap.
- Wire the level from M00-T03 config; default `info`.

## Open questions

- Structured (JSON) logs as an option for the daemon-managed case? Defer unless needed.

## References

- depends on M00-T03 (config-driven level)
- Zig `std.log`, GLib `g_log_set_writer_func`
