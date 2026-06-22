---
id: M02-T04
title: Output manager & configurable surface roles
milestone: M02
status: done
priority: P0
estimate: L
depends_on: [M00-T03, M02-T01]
tags: [wayland, seam, core]
---

## Objective

One daemon, many monitors. Generalise the hardcoded single bar into an output manager that
spawns a configured set of layer-shell surfaces per `GdkMonitor`, reacting to hotplug, with
each surface's role (anchor/size/layer/exclusive zone/namespace) driven by config.

## Context

- POC created exactly one window with hardcoded anchors/zone; current surface creation lives
  in `src/shell/surface.c`.
- gtk4-layer-shell + GDK abstract monitors: `gtk_layer_set_monitor(win, GdkMonitor)`, and
  `GdkDisplay::monitor-added`/`removed` for hotplug (research §5). Raw `wl_output` is *not*
  needed here — that's reserved for M08 protocols GTK doesn't wrap.

## Acceptance criteria

- [x] On startup, enumerate monitors and create each configured surface per monitor.
- [x] `monitor-added` creates the surface set on the new monitor; `monitor-removed` destroys
      and frees the associated surfaces.
- [x] Surface config (from M00-T03): role name, edges/anchors, size, layer (TOP/OVERLAY/etc.),
      exclusive zone, keyboard mode, target monitor(s) (all, or by connector name).
- [x] Each surface loads its UI entry (e.g. `app://local/bar.html`) — different roles can
      load different entry points.
- [x] A monitor-identity channel is published on the bus so the UI knows which monitor it's
      on (for per-monitor widgets, e.g. focused workspace).

## Implementation notes

- The C shim grows a generic `shell_create_surface(SurfaceSpec)` taking a plain-C struct
  (no GTK types in the signature) describing anchors/size/layer/monitor-index; Zig owns the
  policy and calls it per monitor. Keep `on_activate` logic moving into Zig-driven config.
- Pass the `GdkMonitor` by index or connector name across the seam (C resolves index →
  `GdkMonitor`); Zig never holds a `GdkMonitor*`.
- Publish `shell.monitors` on the bus (connectors, geometry, scale) — reuses M01; the UI and
  later services (M03 monitor mapping) consume it.

## Open questions

- How the UI entry point knows its monitor + role: query param on the `app://` URL, or a
  `ready`-time message. Lean query param (`app://local/bar.html?monitor=DP-1&role=bar`) —
  simplest and available before first paint.

## References

- `src/shell/output.c`, `src/shell/surface.c`, research §5 (multi-monitor / GdkMonitor)
- depends on M00-T03 (surface config), M02-T01 (asset entry points)
