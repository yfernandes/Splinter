# M08 — Wayland Surfaces

> Capabilities that gtk4-layer-shell doesn't give us: locking the screen, knowing when the
> user is idle, listing windows compositor-agnostically, and capturing the screen. These
> need raw Wayland protocol bindings driven against the same `wl_display` GDK already owns.

## Goal

Bind the extra Wayland protocols on top of GDK's existing connection and expose them on the
bus: session lock, idle notification, foreign-toplevel management, and screencopy.

## Scope

- **Protocol foundation:** wayland-scanner-generated bindings + extracting `wl_display`/
  registry from GDK so we bind globals on the connection GTK already manages.
- `ext-session-lock-v1`, `ext-idle-notify-v1`,
  `wlr-foreign-toplevel-management-unstable-v1`, `wlr-screencopy-unstable-v1`.

## Decisions

- **Reuse GDK's `wl_display`** via `gdk_wayland_display_get_wl_display` rather than opening a
  second connection (research §2). Bind our extra globals in a registry listener on it.
- **Generate bindings with wayland-scanner** from the protocol XML into C, compiled beside
  the Wayland service; Zig drives via small opaque wrappers (same seam discipline as GTK).
- **Foreign-toplevel** here is the compositor-agnostic window list — complementary to
  Hyprland's `clients` (M03); a Hyprland-only setup can prefer M03, but this generalises.

## Exit criteria

- [x] We can bind a custom global on GDK's display without disturbing GTK.
- [ ] Locking works: all outputs covered, compositor reports `locked`, unlock restores.
- [x] Idle/resume events published; foreign-toplevel list published; a screen capture frame
      can be produced.

## Tasks

- [x] M08-T01 — Wayland protocol foundation (scanner + GDK display reuse)
- [x] M08-T02 — Session lock (`ext-session-lock-v1`)
- [x] M08-T03 — Idle notify + foreign-toplevel management
- [x] M08-T04 — Screencopy (`wlr-screencopy-unstable-v1`)
