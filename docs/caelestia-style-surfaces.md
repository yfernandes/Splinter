# Caelestia-style surfaces: rounded monitor border + dynamic exclusive zone

This document describes how to implement the Caelestia aesthetic in zig-shell:
a permanent rounded border around each monitor, drawers that emerge from it
organically, and a bar that can show/hide while keeping the padding between the
border and app windows constant.

## What the effect looks like

```
╔══════════════════════════════════════════════════╗
║  [bar — top, exclusive zone = 40px]              ║
╠══════════════════════════════════════════════════╣
║                                                  ║
║   app windows live here (tiled by Hyprland)      ║
║                                                  ║
╚══════════════════════════════════════════════════╝
    ↑ rounded corner drawn by the border surface
```

When the bar hides, the exclusive zone drops to 0. The border stays fixed
(it is pinned to all four edges as a transparent overlay), and Hyprland
retiles windows to fill the newly vacated strip — the gap between the
border corners and window content stays the same because the border corners
are cosmetic (drawn inside its own transparent surface), not structural.

---

## Can we do it now?

**Mostly yes.** The building blocks are all present.  What's missing is one
IPC command and a thin C call — both are small additions.

### What already works

| Capability | Where it lives |
|---|---|
| Multiple layer-shell surfaces per monitor | `output/manager.zig` + `shell_create_surface` |
| Arbitrary layer (`overlay`, `top`, `bottom`) | `ShellSurfaceSpec.layer` |
| Exclusive zone set at creation time | `ShellSurfaceSpec.exclusive_zone` |
| Full-screen transparent overlay (anchor all four edges, size = 0×0) | same |
| Per-monitor surface instantiation | `targetsMonitor()` + `?monitor=` URL param |
| CSS `border-radius` + `box-shadow` in WebKit | plain CSS — works today |

### What needs to be added

#### 1. Dynamic exclusive zone (`shell.surface.set_exclusive_zone` IPC command)

`gtk_layer_set_exclusive_zone()` can be called at any time after the surface
is mapped — it takes effect immediately and Hyprland retiles around it.

To wire this up:

1. Add a `SurfaceHandle` lookup by name in `OutputManager` (already has `surfaces: ArrayList(SurfaceHandle)`).
2. Add an IPC command handler in the broker: `shell.surface.set_exclusive_zone { name, zone }`.
3. The handler calls `seam.shell_set_exclusive_zone(handle, zone)` — a one-liner in `shell.c`.

The schema change generates a new TypeScript type automatically via `zig build ipc-types`.
The bar's TS code calls `ipc.command('shell.surface.set_exclusive_zone', { name: 'bar', zone: 0 })` on hide.

**Estimated effort:** ~1 task (~2–3 hours: schema entry, broker handler, C helper, bar TS toggle).

#### 2. The border surface itself

This is a new surface config entry in `shell.yaml`:

```yaml
surfaces:
  - name: border
    entry: border.html
    layer: overlay
    anchor_top: true
    anchor_bottom: true
    anchor_left: true
    anchor_right: true
    width: 0          # width=0,height=0 with all-anchors = full screen
    height: 0
    exclusive_zone: 0  # must NOT reserve space — it's a cosmetic overlay
    keyboard_mode: none
```

The HTML/CSS renders a transparent `div` the full viewport size, with a
rounded `outline` or `box-shadow` to paint the border visually — no GTK
drawing code needed.  Because the surface is on the `overlay` layer it
renders above everything including the bar.

**Estimated effort:** ~1 hour (CSS + yaml entry).

---

## Architecture of the three surface types

```
layer: overlay   → border surface (cosmetic only, pointer-passthrough*)
layer: top       → bar (exclusive zone = 40 when visible, 0 when hidden)
layer: top       → drawers that should push content (exclusive zone > 0)
layer: overlay   → drawers that float over content (exclusive zone = 0)
```

\* **Pointer passthrough:** GTK4 layer-shell supports
`gtk_layer_set_keyboard_mode(NONE)` but not full pointer passthrough via the
`zwlr-layer-shell` protocol directly — the surface still captures clicks.
The workaround is to set the surface's input region to empty via the Wayland
`wl_surface.set_input_region` protocol (a one-liner in C using
`wl_compositor_create_region`).  Without this, the border surface would eat
mouse events over the corners.  This is the one piece that needs a small
new C helper.

---

## Drawer behavior: two modes

### Push-content drawers (same as the bar)
Set `exclusive_zone > 0` when open, `0` when closed.  The compositor
retiles windows around them.  Use for: notification tray, system panel —
anything where you want app windows to *not* be covered.

### Overlay drawers (float over content)
`exclusive_zone = 0` always, `layer: overlay`.  Slide in via CSS
`transform: translateX()`.  Use for: launcher, search, quick-settings — anything
ephemeral that should cover what's behind it.

Both are driven by the same `shell.surface.set_exclusive_zone` command plus CSS
animation in the WebKit surface.

---

## Open questions before implementing

1. **Pointer passthrough on the border surface** — do we implement it as a
   Wayland input-region call in C, or do we accept that the corners eat clicks
   and live with it during dev?
2. **Surface visibility vs. exclusive zone** — hiding a surface (`gtk_widget_set_visible(false)`)
   automatically sets its exclusive zone to 0 in gtk4-layer-shell.  Should
   `shell.surface.set_exclusive_zone` be replaced by a broader
   `shell.surface.set_visible` command that handles both?
3. **Border radius value** — hard-coded in CSS or exposed as a config key in
   `shell.yaml`?

---

## Suggested task breakdown

| Task | Scope |
|---|---|
| `shell.surface.set_exclusive_zone` IPC command | Zig schema + broker handler + C helper |
| Border surface (static) | CSS + yaml config |
| Bar hide/show toggle | TS command call + CSS transition |
| Pointer passthrough on border surface | C helper (`wl_surface.set_input_region`) |
| Overlay drawer template | HTML/CSS skeleton shell authors can copy |
