# Config reference

zig-shell reads static YAML config from `$XDG_CONFIG_HOME/zig-shell/config.yaml`, falling
back to `~/.config/zig-shell/config.yaml`. If `shell.lua` exists beside it, Lua takes
precedence and must return the same config shape described here.

All fields are optional. An empty config starts the reference bar from `shell/index.html`
with info logging.

## Maintenance model

The runtime schema is the Zig config model in `src/core/config/config.zig`; this document
is the human reference for that model. Keep this file in sync when changing `ParsedConfig`,
`SurfaceConfig`, `PluginConfig`, or `PluginChannelsConfig`. The bus API reference is
generated from `src/core/ipc/schema.zig` with `zig build ipc-reference`.

## Top-level fields

| Field       | Type                     | Default                 | Consumed by                    | Description                                                                              |
| ----------- | ------------------------ | ----------------------- | ------------------------------ | ---------------------------------------------------------------------------------------- | ------ | ---------- | ------------------------- |
| `ui_path`   | string                   | `shell`                 | `core/assets`, `shell/runtime` | Directory served to WebKitGTK. Relative paths resolve from the daemon working directory. |
| `log_level` | `debug                   | info                    | warn                           | err`                                                                                     | `info` | `core/log` | Minimum daemon log level. |
| `surfaces`  | array of `SurfaceConfig` | one default bar surface | `shell/runtime`, `core/output` | Layer-shell windows to create. If omitted, one default surface is synthesized.           |
| `plugins`   | array of `PluginConfig`  | `[]`                    | `core/plugins`, `core/ipc`     | Out-of-process plugins spawned by the daemon.                                            |

## `SurfaceConfig`

Each surface becomes one GTK4/WebKit view on a layer-shell surface.

| Field                 | Type                       | Default      | Consumed by                    | Description                                                                                                                                                                                                  |
| --------------------- | -------------------------- | ------------ | ------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | --------------- | ---------------------------------------- | ----------------------- |
| `name`                | string                     | `bar`        | `shell/runtime`                | Stable surface name. Also exposed to the UI through the surface URL query.                                                                                                                                   |
| `entry`               | string                     | `index.html` | `core/assets`, `shell/runtime` | HTML file inside `ui_path` to load for this surface.                                                                                                                                                         |
| `singleton`           | boolean                    | `false`      | `core/output`, `shell/runtime` | Create at most one instance of this surface instead of one matching instance per monitor. Experimental for measuring one-WebView layouts; layer-shell may still confine the window to one compositor output. |
| `layer`               | `background                | bottom       | top                            | overlay`                                                                                                                                                                                                     | `top`           | `shell/runtime`                          | gtk4-layer-shell layer. |
| `anchor_left`         | boolean                    | `true`       | `shell/runtime`                | Anchor the surface to the left screen edge.                                                                                                                                                                  |
| `anchor_right`        | boolean                    | `true`       | `shell/runtime`                | Anchor the surface to the right screen edge.                                                                                                                                                                 |
| `anchor_top`          | boolean                    | `false`      | `shell/runtime`                | Anchor the surface to the top screen edge.                                                                                                                                                                   |
| `anchor_bottom`       | boolean                    | `true`       | `shell/runtime`                | Anchor the surface to the bottom screen edge.                                                                                                                                                                |
| `width`               | number                     | `0`          | `shell/runtime`                | Requested width in pixels. `0` lets layer-shell/compositor choose from anchors.                                                                                                                              |
| `height`              | number                     | `40`         | `shell/runtime`                | Requested height in pixels.                                                                                                                                                                                  |
| `exclusive_zone`      | number                     | `40`         | `shell/runtime`                | Reserved screen edge space in pixels. Use `0` for overlay-style surfaces.                                                                                                                                    |
| `keyboard_mode`       | `none                      | exclusive    | on_demand`                     | `none`                                                                                                                                                                                                       | `shell/runtime` | How the surface receives keyboard focus. |
| `passthrough_input`   | boolean                    | `false`      | `shell/runtime`                | Set an empty Wayland input region so all pointer events pass through the surface. Useful for cosmetic overlays.                                                                                              |
| `transparent_surface` | boolean                    | `false`      | `shell/runtime`                | Make the GTK window and WebKit view backgrounds transparent for alpha-composited overlays.                                                                                                                   |
| `low_memory_webkit`   | boolean                    | `false`      | `shell/runtime`                | Use WebKit's document-viewer cache model and disable page/media caches that shell UI surfaces do not need. Keeps JavaScript, WebGL, and hardware acceleration enabled.                                       |
| `input_region_x`      | number                     | `0`          | `shell/runtime`                | Left edge of a rectangular pointer input region. Ignored unless `input_region_width` or `input_region_height` is non-zero.                                                                                   |
| `input_region_y`      | number                     | `0`          | `shell/runtime`                | Top edge of a rectangular pointer input region. Ignored unless `input_region_width` or `input_region_height` is non-zero.                                                                                    |
| `input_region_width`  | number                     | `0`          | `shell/runtime`                | Width of the rectangular pointer input region. If `0` while height is set, the monitor width is used.                                                                                                        |
| `input_region_height` | number                     | `0`          | `shell/runtime`                | Height of the rectangular pointer input region. If `0` while width is set, the monitor height is used.                                                                                                       |
| `monitors`            | array of strings or `null` | `null`       | `core/output`, `shell/runtime` | Connector names to target, such as `DP-1`. `null` means all monitors.                                                                                                                                        |

## `PluginConfig`

Plugins are subprocesses that connect back to the daemon socket and identify themselves
before publishing events or receiving commands.

| Field              | Type                       | Default  | Consumed by                | Description                                                      |
| ------------------ | -------------------------- | -------- | -------------------------- | ---------------------------------------------------------------- |
| `name`             | string                     | required | `core/plugins`, `core/ipc` | Plugin identity. Dynamic channels must start with `ext.<name>.`. |
| `binary`           | string                     | required | `core/plugins`             | Executable passed to `execvp`.                                   |
| `args`             | array of strings or `null` | `null`   | `core/plugins`             | Extra argv entries after `binary`.                               |
| `min_core_version` | number                     | `1`      | `core/ipc`                 | Minimum IPC/core version accepted by the plugin handshake.       |
| `channels`         | `PluginChannelsConfig`     | `{}`     | `core/ipc`                 | Event and command channels this plugin owns.                     |
| `subscribe`        | array of strings or `null` | `null`   | `core/ipc`                 | Built-in channels the plugin may subscribe to.                   |
| `restart_on_exit`  | boolean                    | `true`   | `core/plugins`             | Whether the daemon restarts the plugin after an unexpected exit. |

## `PluginChannelsConfig`

| Field      | Type                       | Default | Consumed by | Description                                     |
| ---------- | -------------------------- | ------- | ----------- | ----------------------------------------------- |
| `events`   | array of strings or `null` | `null`  | `core/ipc`  | Dynamic event channels the plugin may publish.  |
| `commands` | array of strings or `null` | `null`  | `core/ipc`  | Dynamic command channels the plugin may handle. |

Plugin channels are intentionally outside the built-in typed schema. The broker validates
that declared channels live under `ext.<plugin-name>.*`; the plugin owns their JSON shapes
and should ship TypeScript declarations for shell authors.

## Complete example

```yaml
ui_path: /home/user/my-shell
log_level: info

surfaces:
  - name: bar
    entry: index.html
    layer: top
    anchor_left: true
    anchor_right: true
    anchor_top: false
    anchor_bottom: true
    width: 0
    height: 40
    exclusive_zone: 40
    keyboard_mode: none
    monitors: [DP-1]

plugins:
  - name: sysload
    binary: python3
    args: ["/home/user/my-shell/plugins/sysload.py"]
    min_core_version: 1
    channels:
      events: [ext.sysload.load]
      commands: []
    subscribe: [hyprland.activeworkspace]
    restart_on_exit: true
```

## Related

- `config.example.yaml`
- `docs/lua-config.md`
- `docs/ipc-reference.md`
- `docs/first-bar.md`
