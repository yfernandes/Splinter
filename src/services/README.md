# `src/services/` — subsystem service modules

One subdirectory per Linux subsystem. Each module turns a noisy subsystem into
clean reactive state and publishes it on the IPC bus, and registers any commands
the UI can invoke. Adding a feature = adding a module here + its channels. If a
subsystem needs C glue, place it beside the service and expose a narrow opaque
header for Zig.

## Module convention (the shape every service follows)

Established by the first service (`M03` Hyprland) and copied by the rest:

- `init(core)` — set up resources, register channels/commands with the broker.
- owns its own I/O (a socket loop, a `pw_thread_loop`, GIO D-Bus callbacks…),
  marshalling onto the main loop before publishing (the `M01-T02` threading rule).
- `deinit()` — clean shutdown.
- channels are dotted + service-first (`hyprland.workspaces`, `audio.default`),
  with payload types declared once in the typed schema (`M01-T04`).

## Planned modules (created when their milestone starts)

| Dir              | Subsystem                              | Milestone |
| ---------------- | -------------------------------------- | --------- |
| `hyprland/`      | Hyprland socket1/socket2 IPC           | M03 |
| `dbus/`          | shared GIO D-Bus helper (foundation)   | M04-T01 |
| `sysstat/`       | CPU/mem/disk via procfs/statvfs        | M04 |
| `brightness/`    | backlight via sysfs                    | M04 |
| `power/`         | UPower + power-profiles-daemon         | M04 |
| `audio/`         | PipeWire nodes/volume/defaults         | M05 |
| `mpris/`         | MPRIS media players                    | M05 |
| `network/`       | NetworkManager (wifi/ethernet)         | M06 |
| `bluetooth/`     | BlueZ                                  | M06 |
| `notifications/` | freedesktop notification server        | M07 |
| `tray/`          | StatusNotifier host + DBusMenu         | M07 |
| `wayland/`       | session-lock, idle, toplevels, screencopy | M08 |
| `auth/`          | PAM helper, polkit agent, greetd       | M09 |

> `dbus/` is a shared foundation (`M04-T01`) reused by power/network/bluetooth/
> notifications/tray/mpris/auth.
