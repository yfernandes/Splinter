# `src/core/` — application core

Application infrastructure shared by the shell runtime and services. Most of it
is pure Zig; small C helpers live here when the semantic owner is a core module
(for example WebKit IPC transport, asset scheme registration, or GLib log
forwarding).

| Subdir    | Role | Milestone |
| --------- | ---- | --------- |
| `ipc/`    | broker, envelope, typed schema, WebKit transport glue | M01 |
| `assets/` | UI bundle asset resolver and WebKit app-scheme glue | M02 |
| `config/` | YAML config discovery + parsing into a typed struct | M00-T03 |
| `log/`    | leveled, scoped logging facility and GLib log forwarding | M00-T04 |
| `output/` | output manager — one surface set per monitor | M02 |
| `state/`  | normalised reactive state store (the single source of truth) | M01/M03 |

## Conventions

- The IPC broker is the spine: services `publish` events and `registerCommand`;
  the UI subscribes/commands over the transport.
- Zig modules import only translate-c-safe headers. GTK/GLib/WebKit types stay
  in C implementation files.
- Threading rule (defined in `M01-T02`): GTK/WebKit calls happen on the GLib main
  loop; service threads marshal onto it before publishing.
