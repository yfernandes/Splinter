# `src/c/` — the C seam

The **only** place C lives. A thin GObject adapter between the Zig core and
GTK4 / gtk4-layer-shell / WebKitGTK. It is plumbing, not application logic.

- `shell.h` — the narrow, **GTK-free** C API surface the Zig core calls. Zig
  may `@cImport` this header (it has no `_Pragma`-bearing GTK includes).
- `shell.c` — GTK app + window lifecycle, layer-shell surface config, and WebKit embed.
- `ipc.c` / `ipc.h` — WebKit message-handler transport. Generic JSON relay only; no
  channel or payload knowledge.
- `log.c` / `log.h` — GLib log forwarding into Zig's logger.
- `main.c` — **temporary** C entry point. `M00-T02` flips the entry to
  `src/main.zig` (Zig owns `main`, calls `shell_run()`); this file goes away then.

## Rules

- All C sources here are globbed by `build.zig` (`src/c/*.c`) — just add a file.
- Why C and not Zig: Zig 0.16 `translate-c` can't expand GTK's `_Pragma` macros,
  and `zig build-exe` hits a GCC 16 `.sframe` relocation bug. We compile via
  `zig cc`. This is a *technical* constraint — elsewhere, native Zig is preferred
  and `@cImport` is fine on translate-c-clean headers.
- Keep this layer minimal. Application behaviour (IPC, state, services) goes in
  `src/core/` and `src/services/`, never here.

See `Tasks/milestones/M00-foundation/` and the architecture memory.
