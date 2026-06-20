# zig-shell

A Hyprland shell bar built in Zig. GTK4 window with gtk4-layer-shell anchored to the bottom edge, WebKitGTK rendering the UI.

## Stack

| Layer | Library |
|-------|---------|
| Window | GTK4 |
| Wayland shell surface | gtk4-layer-shell |
| UI renderer | webkitgtk-6.0 |
| Language | Zig 0.16 |

## Architecture

```
src/
  main.zig          ← Zig entry point (arrives in M00-T02; owns IPC/state/output)
  c/                ← the C seam — thin GObject plumbing, the only C in the tree
    shell.c           gtk init, layer-shell config, webkit embed, IPC relay
    shell.h           narrow GTK-free API the Zig core calls
    main.c            temporary C entry (replaced by main.zig in M00-T02)
  core/             ← Zig application core
    ipc/ config/ log/ output/ state/
  services/         ← one module per subsystem (hyprland, audio, dbus, …)
ui/                 ← web front-end (HTML/CSS/TypeScript), talks IPC only
  index.html  lib/  widgets/  themes/  fixtures/
protocols/          ← vendored Wayland protocol XML (M08)
```

Each directory has a `README.md` describing its role. The C seam is stable
plumbing; everything interesting is Zig above it, and the UI is web tech that
only ever speaks the typed IPC bus. Planning lives in `Tasks/`.

## Dependencies

```
gtk4
gtk4-layer-shell      # pkg-config: gtk4-layer-shell-0
webkitgtk-6.0         # GTK4 build — NOT webkit2gtk-4.1 (that's GTK3)
```

On Arch:

```sh
sudo pacman -S gtk4 gtk4-layer-shell webkitgtk-6.0
```

## Build

```sh
zig build        # produces zig-out/bin/zig-shell
zig build run    # build and launch
```

Requires a running Wayland compositor that supports `zwlr_layer_shell_v1` (Hyprland, sway, etc.).
