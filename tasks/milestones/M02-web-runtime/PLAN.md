# M02 — Web Runtime

> The web half becomes a real authoring environment, and one core learns to drive many
> surfaces. After this, building a widget is a pure front-end activity against the M01 bus.

## Goal

Serve the UI bundle to the WebView, support fast iteration (hot reload + browser dev),
establish the widget/state conventions UI authors follow, and have the output manager spawn
the right surfaces on the right monitors.

## Scope

- **Asset delivery:** how `ui/` reaches the WebView (custom URI scheme vs local HTTP).
- **Hot reload:** edit-save-see-it loop, plus the browser-dev story leaning on M01 mock mode.
- **Widget conventions:** the blessed way to wire a widget to a channel; theming hooks.
- **Output manager:** map `GdkMonitor`s to surface sets; handle hotplug.
- **Surface roles:** generalise the single bar into configurable roles (bar/overlay/etc.).

## Decisions

- **Asset delivery via a custom WebKit URI scheme** (`app://`) served by the core, rather
  than embedding a TCP HTTP server, to avoid ports/firewall/security concerns for the
  shipped product. A localhost HTTP option may exist purely for browser-based dev.
- **Multi-output via GdkMonitor**, not raw `wl_output`: gtk4-layer-shell exposes
  `gtk_layer_set_monitor(window, GdkMonitor)`; GDK already tracks add/remove. (Raw
  `wl_output` is only needed for protocols GTK doesn't wrap — that's M08.)

## Exit criteria

- [ ] The bar's HTML/CSS/JS loads from `ui/` via the chosen scheme (no more `data:` URI).
- [ ] Editing a UI file and reloading shows the change without rebuilding the daemon.
- [ ] A widget can be authored entirely in `ui/` against the M01 client and a documented
      convention, with no Zig changes.
- [ ] Plugging/unplugging a monitor adds/removes its surface set correctly.
- [ ] A surface's role/anchor/size/layer is config-driven, not hardcoded in `shell.c`.

## Tasks

- [ ] M02-T01 — Asset delivery via custom URI scheme
- [ ] M02-T02 — Hot reload & browser-dev workflow
- [ ] M02-T03 — Widget & state conventions + theming
- [ ] M02-T04 — Output manager & configurable surface roles
