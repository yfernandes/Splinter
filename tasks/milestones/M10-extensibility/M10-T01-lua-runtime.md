---
id: M10-T01
title: zig-shell-lua — Lua as external IPC client
milestone: M10
status: todo
priority: P1
estimate: L
depends_on: [M01-T02, M03-T02]
tags: [lua, scripting, extensibility, ipc]
---

## Objective

Build `zig-shell-lua` — a standalone binary (and optionally a library) that connects to the
daemon's IPC socket as a regular client and exposes a clean Lua API onto the bus. Users write
Lua scripts that subscribe to channels, react to events, issue commands, and orchestrate
multiple systems (Hyprland + Neovim + shell state) without embedding any code in the daemon.

## Context

- Lua is **not** embedded in the Zig core. It runs in a separate process (`zig-shell-lua`)
  that connects via the M01 IPC socket transport — the same transport the UI bundle uses.
  This was the settled decision in M10-PLAN (out-of-process, not in-process scripting).
- The use case is coordination: "when I switch workspace, tell Hyprland to change layout and
  tell Neovim to reload config." This is not a daemon service; it's cross-system glue.
- **`ziglua`** (by `natecraddock`) is the selected binding. It wraps the Lua C API safely,
  compiles from source via the Zig package manager, and supports LuaJIT and standard Lua.

## Acceptance criteria

- [ ] `zig-shell-lua <script.lua>` connects to the daemon socket and runs the script.
- [ ] Lua API:
  - `subscribe(channel, fn)` — register a callback invoked on each event.
  - `publish(channel, payload_table)` — send an event on a channel.
  - `command(channel, args_table) -> reply_table` — send a command, block for reply.
  - `register_command(channel, fn)` — register a command handler (adds to the bus).
- [ ] Lua tables ↔ IPC envelope payloads round-trip cleanly (JSON-representable shapes only).
- [ ] Errors in a script are caught, logged with file+line context, and `zig-shell-lua` exits
      non-zero — they do not crash or hang the daemon.
- [ ] A reload mechanism: sending SIGHUP (or a `zig-shell-lua` sub-command) re-sources the
      script against the same live daemon connection.
- [ ] An example script demonstrates: subscribe to a Hyprland workspace event and issue a
      Hyprland dispatch command in response.

## Implementation notes

- Sandboxing: restrict `os`, `io`, `package`, and `debug` by default. The script gets the
  bus API + safe stdlib. Widen deliberately if there's demand.
- Payload validation: a script publishing to a built-in channel must pass the schema check
  at the broker (M01-T04); `ext.*` channels are untyped at the broker but namespace-isolated.
- Dynamically-registered channels go under `ext.<name>.*` — see M10-T02 for how these are
  exposed to typed TypeScript UIs via generated `.d.ts`.
- Threading: `zig-shell-lua` is a single-threaded process; IPC is async (event loop or
  blocking socket reads). Pick one model and document it.

## Open questions

- One shared Lua state vs one state per script when running multiple scripts — lean: one
  process per script (natural isolation via OS); users compose scripts with shell or a root
  coordinator script.
- Whether `zig-shell-lua` should also be usable as a library that other binaries embed (e.g.
  a shell author's Zig-based runner). Defer unless there's concrete demand.

## References

- M10-PLAN (settled: Lua as external IPC client, not embedded runtime)
- M01-T02 (broker / socket transport), M01-T04 (typed schema, `ext.*` namespace)
- ziglua: https://github.com/natecraddock/ziglua
