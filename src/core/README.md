# `src/core/` — the Zig application core

Everything above the seam. Pure Zig, no GObject. Owns IPC, state, and the
surface lifecycle; service modules (`src/services/`) plug into it.

| Subdir    | Role | Milestone |
| --------- | ---- | --------- |
| `ipc/`    | message broker, envelope, transport interface, typed schema | M01 |
| `config/` | YAML config discovery + parsing into a typed struct         | M00-T03 |
| `log/`    | leveled, scoped logging facility                            | M00-T04 |
| `output/` | output manager — one surface set per `GdkMonitor`           | M02 |
| `state/`  | normalised reactive state store (the single source of truth)| M01/M03 |

## Conventions

- The IPC broker is the spine: services `publish` events and `registerCommand`;
  the UI subscribes/commands over the transport. Nothing here touches GTK
  directly — it calls the `src/c/` seam.
- Threading rule (defined in `M01-T02`): GTK/WebKit calls happen on the GLib main
  loop; service threads marshal onto it before publishing.
