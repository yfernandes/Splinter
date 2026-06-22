# Packaging and Publishing

zig-shell ships as three separate things:

| Artifact | Audience | Contents |
|----------|----------|----------|
| Daemon | end users and distro packages | `bin/zig-shell` only |
| SDK tarball | shell authors | `sdk/lib`, typed fixtures, SDK README, and TS config |
| Reference bundle tarball | shell authors | the standalone `shell/` starter bundle |

The daemon does not install `shell/`. Shell authors pass their own bundle path with
`zig-shell <path-to-bundle>` or configure `ui_path` in `config.yaml`.

## Versioning

Daemon, SDK, and reference bundle version together for now. The current pre-release version
is `0.1.0-dev`; release artifacts use matching names:

```sh
zig-shell-sdk-0.1.0-dev.tar.gz
zig-shell-reference-0.1.0-dev.tar.gz
```

Split SDK and daemon versions later only if shell authors need SDK-only releases.

## Build and Install

Build dependencies:

| Arch package | Purpose |
|--------------|---------|
| `zig` | Zig 0.16 build toolchain |
| `pkgconf` | pkg-config metadata lookup |
| `gtk4` | GTK4 window/runtime |
| `gtk4-layer-shell` | layer-shell surface support |
| `webkitgtk-6.0` | GTK4 WebKit runtime; do not use `webkit2gtk-4.1` |
| `pipewire` | audio service integration |
| `wayland` | Wayland client headers/runtime |
| `libpng` | image helper dependency |
| `pam` | auth helper integration |
| `polkit` | polkit agent integration |
| `lua` | Lua 5.4 config/runtime |
| `npm` | reference bundle and SDK type-check loops |

Runtime dependencies are the same native libraries except `zig`, `pkgconf`, and `npm`.

Install the daemon into a prefix:

```sh
zig build install -Doptimize=ReleaseSafe -p /usr
```

That install step writes only the daemon binary:

```text
/usr/bin/zig-shell
```

Build release helper artifacts:

```sh
zig build package
ls zig-out/dist/
```

Use `zig build sdk-dist` or `zig build reference-dist` to create only one tarball.

## Launch Examples

systemd user service:

```ini
[Unit]
Description=zig-shell daemon
PartOf=graphical-session.target
After=graphical-session.target

[Service]
ExecStart=/usr/bin/zig-shell %h/.config/zig-shell/shell
Restart=on-failure
RestartSec=1

[Install]
WantedBy=graphical-session.target
```

Hyprland:

```ini
exec-once = zig-shell ~/.config/zig-shell/shell
```

## How to Publish Manually

1. Choose the release version and update the shared version in `build.zig`,
   `sdk/package.json`, and `shell/package.json`.
2. Regenerate public API artifacts:
   `zig build ipc-types ipc-reference`.
3. Verify:
   `zig build test`, `cd sdk && npm run typecheck`, and
   `cd shell && npm run typecheck && npm run build`.
4. Create release tarballs:
   `zig build package -Doptimize=ReleaseSafe`.
5. Create and push a signed tag, for example `v0.1.0`.
6. Upload `zig-out/dist/zig-shell-sdk-<version>.tar.gz` and
   `zig-out/dist/zig-shell-reference-<version>.tar.gz` to the GitHub release.
7. Build the daemon package from `packaging/aur/PKGBUILD`, update `pkgver`,
   `source`, and checksums, then publish to AUR once the first human setup is done.

The first registry-style SDK publish is deliberately deferred. The tarball path keeps the
SDK importable without requiring npm or JSR ownership setup.
