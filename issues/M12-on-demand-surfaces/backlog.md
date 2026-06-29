# M12 — On-demand Surfaces

> Let UI bundles spawn regular floating windows on request — the missing surface type
> between "always-on layer-shell bar" and "nothing".

## Goal

Add a second surface kind to the framework: a plain `GtkApplicationWindow` (no layer shell)
that the UI bundle can open on demand via an IPC command. The compositor treats it as a
normal XDG toplevel — the user can move it, resize it, and close it like any other window.

The motivating use case is the reference bar's "click → system info popup", but the mechanism
is general: any shell author can use it for settings panels, scratchpads, or quick-look
overlays.

## Context

Today every surface in zig-shell is a layer-shell surface. `surface.c` always calls
`gtk_layer_init_for_window()`, so all surfaces are anchored, sized, and layered by the
compositor without the user being able to move them. A `<dialog>` inside the bar's WebKit
view is clipped to the bar's own surface height and can't escape it.

What's needed is a `shell_create_popup()` path that skips the layer-shell init and lets the
compositor place the window as a floating toplevel.

## Scope

- A new C helper function that creates a plain `GtkApplicationWindow` with a WebKit view,
  no layer-shell init.
- A new IPC command pair — open and close — registered in `schema.zig` and handled in Zig.
- A `shell/popup.html` page (and matching TS entry point) for the reference popup content.
- Update the reference bar (`shell/main.ts`) to use the IPC command instead of `<dialog>`.

## Decisions

- **No layer shell on popup windows.** The compositor (Hyprland) places them as floating
  toplevels. We don't try to position them ourselves; the user moves them.
- **URL is caller-specified.** The open command takes an optional URL so shell authors can
  load whatever they want in the popup. Default: `app://local/popup.html`.
- **One popup at a time (for now).** The handler tracks the current popup handle and brings
  it to the front instead of opening a second one.

## Exit criteria

- [x] Clicking the reference bar opens a centered floating window the user can move and resize.
- [x] The popup shows CPU, memory, battery, and network info from live IPC channels.
- [x] Closing the popup (window chrome or Escape) works; clicking the bar again re-opens it.
- [x] The IPC command is typed end-to-end (schema → generated TS types → SDK).

## Tasks

- [x] M12-T01 — Popup surface: IPC command, GTK window, reference popup page
- [x] M12-T02 — Caelestia-style border surface + dynamic exclusive zone
- [ ] M12-T03 — Dynamic multi-rect input region (panel-driven passthrough)
