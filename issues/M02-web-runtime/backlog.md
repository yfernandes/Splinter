# M02 — Web Runtime

> The daemon learns to serve a shell author's UI bundle and drive many surfaces. After this,
> writing a widget for zig-shell is a pure front-end activity against the M01 bus.

## Goal

Deliver a user-supplied UI bundle to the WebView, support fast iteration (hot reload +
browser dev against mock fixtures), establish the widget/state conventions shell authors
follow, and have the output manager spawn the right surfaces on the right monitors.

## Context

zig-shell is a **framework**: shell authors run `zig-shell <path-to-bundle>`, where
`<path-to-bundle>` is their own UI bundle (HTML/CSS/TypeScript). The `shell/` directory in
this repo is the **reference/test bundle** used to develop and exercise the runtime — not
the end-user shell.

## Scope

- **Asset delivery:** how a shell author's UI bundle reaches the WebView (custom URI scheme
  pointing at the user-supplied path, vs local HTTP). `shell/` is the reference bundle used
  for testing this mechanism.
- **Hot reload:** edit-save-see-it loop for shell authors, plus the browser-dev story
  leaning on M01 mock mode (develop with no daemon/compositor running).
- **Widget conventions:** the recommended way for shell authors to wire a widget to a
  channel; theming hooks.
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

- [x] The daemon accepts a bundle path argument and serves it to the WebView via the chosen
      scheme (no more hardcoded `data:` URI); the reference bundle in `shell/` is used to
      verify this.
- [ ] Editing a bundle file and reloading shows the change without rebuilding the daemon.
- [ ] A widget can be authored against the M01 SDK and a documented convention, with no
      Zig changes required.
- [ ] Plugging/unplugging a monitor adds/removes its surface set correctly.
- [ ] A surface's role/anchor/size/layer is config-driven, not hardcoded in `shell.c`.

## Tasks

- [x] M02-T01 — Asset delivery via custom URI scheme
- [x] M02-T02 — Hot reload & browser-dev workflow
- [x] M02-T03 — Reference bundle skeleton & SDK developer guide
- [x] M02-T04 — Output manager & configurable surface roles
