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
  main.zig          ← Zig entry point; owns IPC/state/service startup
  shell/            ← GTK runtime: app lifecycle, surfaces, monitors, main-loop helpers
    shell.h           narrow GTK-free ABI imported by Zig
  core/             ← Zig application core
    ipc/ config/ log/ output/ assets/ state/
  services/         ← one module per subsystem (hyprland, audio, dbus, ...)
shell/              ← reference bundle (HTML/CSS/TypeScript), talks IPC only
  index.html  lib/  widgets/  themes/  fixtures/
protocols/          ← vendored Wayland protocol XML (M08)
```

Each major directory has a `README.md` describing its role. C helpers live next
to the Zig module or runtime surface they support; they stay narrow plumbing,
while application policy lives in Zig and the UI only speaks the typed IPC bus.
Planning lives in `tasks/`.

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
zig build package # produces SDK/reference tarballs in zig-out/dist
```

Requires a running Wayland compositor that supports `zwlr_layer_shell_v1` (Hyprland, sway, etc.).

## Author Docs

- [Config reference](docs/config-reference.md)
- [Generated IPC reference](docs/ipc-reference.md)
- [Build your first bar](docs/first-bar.md)
- [Packaging and publishing](docs/packaging.md)
- [Lua config](docs/lua-config.md)
- [Extension recipes](docs/extension-recipes.md)
