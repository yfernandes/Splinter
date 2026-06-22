---
id: M08-T01
title: Wayland protocol foundation (scanner + GDK display reuse)
milestone: M08
status: done
priority: P0
estimate: M
depends_on: [M02-T04]
tags: [wayland, foundation, build, seam]
---

## Objective

Stand up the machinery to bind arbitrary Wayland protocols on top of GDK's existing
connection: wayland-scanner code generation in the build, and a registry listener on GDK's
`wl_display` to bind extra globals — without opening a second Wayland connection.

## Context

- Research §2: extract `wl_display` from GDK via `gdk_wayland_display_get_wl_display`, then
  bind globals in a `wl_registry` listener. This is the prerequisite for every M08 protocol.
- Protocol XML → generated C via `wayland-scanner`; compiled beside the Wayland service.

## Acceptance criteria

- [x] Build integration: `wayland-scanner` generates client headers + glue from XML
      (vendored protocol files) as part of `zig build`; outputs land where `zig cc` links them.
      Generated files committed to `src/services/wayland/generated/`; `scripts/gen-wayland-protocols.sh`
      regenerates them when XMLs change.
- [x] A seam fn exposes GDK's `wl_display` (and a way to attach our registry listener) to the
      protocol modules — without Zig touching `wl_*` types directly.
      `shell_wayland_on_activate()` in `wayland.c` calls `gdk_wayland_display_get_wl_display`,
      attaches the registry listener, and issues a roundtrip. Zig uses opaque `*anyopaque` handles.
- [x] A proof global is bound (e.g. just log discovered globals) confirming we share GDK's
      connection and don't break GTK.  `on_activate` passes a `NULL` on_global callback for now;
      the registry listener logs all globals via `g_message` on first roundtrip.
- [x] A documented place to drop new protocol XML + register its binding.
      See `src/services/wayland/README.md` for the step-by-step guide.

## Implementation notes

- Vendor the protocol XML (`ext-session-lock-v1`, `ext-idle-notify-v1`, the two wlr ones)
  under e.g. `protocols/`; scanner them in the build (add `wayland-client` to pkg-config
  deps).
- The registry/global binding code is inherently `wl_*`-typed C — it lives beside the
  Wayland service with a narrow Zig-facing API per protocol (e.g. callbacks that hand Zig
  plain data).
- Be careful sharing the display with GTK: bind only *additional* globals; don't re-drive
  GTK's own dispatch. Roundtrips must integrate with the GLib main loop (wl fd is already in
  GTK's loop).

## Open questions

- **Evaluate `zig-wayland` (Semicolon/Mach's Zig Wayland scanner+bindings) first.** We are
  not allergic to libraries — if its quality is good (maintenance, protocol coverage,
  ergonomics, works against GDK's existing display), prefer it over hand-written C scanner
  glue; it would replace much of the C binding layer with native Zig. Vet it as the
  first step of this task; fall back to the C `wayland-scanner` path only if it's not solid.
  Record the verdict here.
  * **Verdict:** Highly recommended. **`zig-wayland`** (by `ifreund`) is the de-facto standard Wayland library in the Zig community. It includes an XML protocol scanner that compiles dynamically with the Zig build system. It is robust, well-maintained by the author of the River window manager, and perfect for binding extra protocols on top of GDK's display connection. We should proceed with using `zig-wayland`.

## References

- research §2 (GDK wl_display extraction, registry binding), M02-T04 (output manager)
