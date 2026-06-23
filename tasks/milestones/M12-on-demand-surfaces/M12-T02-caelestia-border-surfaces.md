---
id: M12-T02
title: Caelestia-style border surface + dynamic exclusive zone
milestone: M12
status: done
priority: P2
estimate: M
depends_on: [M12-T01]
tags: [gtk, wayland, layer-shell, ipc, frontend, shell]
---

## Objective

Add two capabilities that unlock the Caelestia aesthetic: (1) a full-screen cosmetic
border surface that renders rounded corners around each monitor as a transparent overlay,
and (2) a `shell.surface.set_exclusive_zone` IPC command so UI bundles can change a
surface's reserved space at runtime. Together these let the bar hide and show while keeping
the gap between the border artwork and app windows constant — the same effect Caelestia
achieves where the bar disappears but the padding stays.

## Context

Today every surface's exclusive zone is fixed at creation time in `ShellSurfaceSpec`.
`gtk_layer_set_exclusive_zone()` accepts runtime changes, but there is no IPC command to
trigger one. A second missing piece is a full-screen overlay surface that passes pointer
events through — the `zwlr-layer-shell` protocol requires an explicit empty input region
for this; GTK alone doesn't expose it.

The reference bar is a good first target: add a toggle button that calls
`shell.surface.set_exclusive_zone { name: "bar", zone: 0 }` on hide and `zone: 40` on
show. A new `border` surface entry in `shell.yaml` draws the rounded corners on top of
everything via `layer: overlay`.

See `docs/caelestia-style-surfaces.md` for the full design writeup and architectural
overview of the three surface types (push-content bar, cosmetic overlay, floating drawer).

## Acceptance criteria

- [ ] New IPC command `shell.surface.set_exclusive_zone { name: string, zone: number }` in
      `src/core/ipc/schema.zig`, replying `{ ok: boolean }`.
- [ ] Zig handler in the broker looks up the surface by name in `OutputManager.surfaces`,
      calls `seam.shell_set_exclusive_zone(handle, zone)`.
- [ ] New C helper `shell_set_exclusive_zone(void *handle, int zone)` in `src/shell/surface.c`
      wrapping `gtk_layer_set_exclusive_zone()`. Declared in `shell.h`.
- [ ] `zig build ipc-types` regenerates `sdk/lib/ipc-types.ts` to include the new command.
- [ ] Border surface: `shell/border.html` + CSS that renders a transparent full-viewport div
      with a rounded `outline` or `box-shadow`. Configured in `shell.yaml` as `layer: overlay`,
      all anchors set, `width: 0`, `height: 0`, `exclusive_zone: 0`, `keyboard_mode: none`.
- [ ] Pointer passthrough on the border surface: `shell_set_input_region_empty(handle)` C
      helper that calls `wl_surface_set_input_region` with an empty `wl_region`, so clicks
      pass through the border surface to windows underneath.
- [ ] Reference bar gets a hide/show toggle: a button in `shell/main.ts` that calls
      `shell.surface.set_exclusive_zone` with zone 0 (hidden) and zone 40 (visible), plus a
      CSS `transform` transition so the bar slides off the top edge smoothly.
- [ ] `zig build` exits clean with no new warnings.

## Implementation notes

**Dynamic exclusive zone — Zig side:**

`OutputManager` already has `surfaces: ArrayList(SurfaceHandle)` with `name` and `handle`
fields. Add a `findSurfaceByName(name: []const u8) ?*anyopaque` helper and call it from
the new broker command handler registered in `src/core/ipc/broker.zig`.

**C helpers to add in `src/shell/surface.c`:**

```c
void shell_set_exclusive_zone(void *handle, int zone) {
    GtkWindow *win = GTK_WINDOW(handle);
    gtk_layer_set_exclusive_zone(win, zone);
}

void shell_set_input_region_empty(void *handle) {
    GtkWidget *widget = GTK_WIDGET(handle);
    GdkSurface *gdk_surface = gtk_native_get_surface(GTK_NATIVE(widget));
    struct wl_surface *wl_surface = gdk_wayland_surface_get_wl_surface(gdk_surface);
    struct wl_compositor *compositor = /* get from display */ ...;
    struct wl_region *region = wl_compositor_create_region(compositor);
    wl_surface_set_input_region(wl_surface, region);
    wl_region_destroy(region);
    wl_surface_commit(wl_surface);
}
```

Getting the `wl_compositor` requires calling `gdk_wayland_display_get_wl_compositor()` on
the `GdkDisplay`. The existing `src/shell/surface.c` already has a `GdkDisplay` reference
from app init — store it or pass it in.

**Border surface CSS sketch:**

```css
html,
body {
  margin: 0;
  background: transparent;
  pointer-events: none;
}
.border {
  position: fixed;
  inset: 0;
  border-radius: 12px;
  outline: 2px solid rgba(255, 255, 255, 0.15);
  box-shadow: 0 0 0 1px rgba(0, 0, 0, 0.4);
}
```

Set `<body style="background: transparent">` and configure the WebKit view's background
colour to transparent (`webkit_web_view_set_background_color` with alpha = 0).

**Bar toggle sketch (TypeScript):**

```typescript
let barVisible = true;
document.getElementById("toggle-btn")!.addEventListener("click", () => {
  barVisible = !barVisible;
  ipc
    .command("shell.surface.set_exclusive_zone", {
      name: "bar",
      zone: barVisible ? 40 : 0,
    })
    .catch(() => {});
  document.getElementById("bar")!.style.transform = barVisible
    ? ""
    : "translateY(-100%)";
});
```

## Open questions

- **Visibility vs. exclusive zone:** `gtk_widget_set_visible(false)` on a layer-shell window
  auto-sets exclusive zone to 0 in gtk4-layer-shell. Should `shell.surface.set_exclusive_zone`
  be broadened to `shell.surface.set_visible` that handles both? Lean: keep them separate;
  `set_visible` is a bigger surface to design and exclusive-zone-only covers the bar-hide case.
- **`wl_compositor` acquisition in C:** The cleanest approach is to store it at app init in
  a module-level static alongside the `GtkApplication`. Needs a small refactor of `src/shell/app.c`.
  Alternative: call `gdk_wayland_display_get_wl_compositor` lazily in the helper. Either is fine.
- **Border radius from config or CSS:** Hard-code 12px in CSS for now, or expose it as a
  `border_radius` key under the surface config in `shell.yaml`? Lean: CSS variable set from
  a `data-` attribute on the body — keeps it in the bundle, not the framework schema.
- **Pointer passthrough timing:** `shell_set_input_region_empty` must be called after the
  surface is mapped (the `wl_surface` isn't valid before then). Hook it onto the `realize`
  signal of the `GtkWidget`, same pattern used for layer-shell init.

## References

- `src/shell/surface.c` — `shell_create_surface`, where new C helpers go
- `src/shell/shell.h` — declarations
- `src/core/output/manager.zig` — `OutputManager.surfaces`, `SurfaceHandle`
- `src/core/ipc/schema.zig` — where to add `shell.surface.set_exclusive_zone`
- `src/core/ipc/broker.zig` — where to register the handler
- `docs/caelestia-style-surfaces.md` — full design writeup
- `shell/main.ts`, `shell/index.html` — reference bar (bar toggle lives here)
- gtk4-layer-shell docs: `gtk_layer_set_exclusive_zone`, `gtk_layer_set_keyboard_mode`
- Wayland protocol: `wl_surface_set_input_region`, `wl_compositor_create_region`
