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
main.zig          ← entry point, owns logic (IPC, state, output management)
src/shell.c       ← thin GObject adapter: gtk init, signal wiring, webkit embed
src/shell.h       ← C API surface (shell_run)
```

The C file is stable plumbing. Everything interesting is Zig.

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
