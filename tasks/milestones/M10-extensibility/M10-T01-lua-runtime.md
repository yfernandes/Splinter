---
id: M10-T01
title: Lua config VM and curated daemon API
milestone: M10
status: done
priority: P1
estimate: L
depends_on: [M00-T03, M01-T02, M03-T02]
tags: [lua, config, scripting, extensibility]
---

## Objective

Embed a Lua VM in the daemon for `shell.lua` programmatic config, exposing a small curated
API onto daemon state and broker commands. Users can write config-as-code in the style of
Neovim, AwesomeWM, WezTerm, and Hyprland, while Zig remains the owner of real subsystem
state and all unsafe/system-facing work.

## Context

- Lua is a **config language**, not the primary plugin runtime. It may run inside the daemon
  because its job is to compute config and bind small coordination hooks, not to implement
  system services or reach into Zig internals.
- The Lua API is intentionally narrow: return config tables, read selected daemon state,
  subscribe to selected events, and issue broker commands. The broker/schema still validate
  what crosses boundaries.
- The heavier extensibility case ("add a VPN service", "publish DNS state", "talk to a new
  daemon") belongs to M10-T02 out-of-process plugins.
- **`ziglua`** (by `natecraddock`) is the selected binding. It wraps the Lua C API safely,
  compiles from source via the Zig package manager, and supports LuaJIT and standard Lua.

## Acceptance criteria

- [x] The daemon discovers and evaluates `shell.lua` from the documented config path when
      present, while YAML remains the simple default path.
- [x] A Lua config file can return a table that validates into the same typed `Config` struct
      produced by the YAML loader.
- [x] If composition stays simple, Lua can import YAML fragments through a daemon-provided
      helper backed by the same YAML parser/validation rules as `config.yaml`.
- [x] Lua API:
  - `config(table)` or returned table — provide daemon config values.
  - `yaml(path) -> table` — optional helper to load declarative fragments with the daemon
    YAML loader, not a separate Lua-side parser.
  - `state.get(channel_or_key) -> table` — read selected daemon state snapshots.
  - `subscribe(channel, fn)` — register a callback invoked on selected events.
  - `command(channel, args_table) -> reply_table` — issue a broker command.
- [x] Lua tables map cleanly to JSON/config-representable shapes; unsupported values fail with
      useful diagnostics.
- [x] Errors in config evaluation are caught and reported with file+line context; the daemon
      either falls back to documented defaults or exits according to the chosen config policy.
- [x] A reload mechanism re-sources `shell.lua` and revalidates config without requiring a
      daemon rebuild.
- [x] An example config demonstrates: compute surface config with variables/functions, subscribe
      to a Hyprland workspace event, and issue a Hyprland dispatch command in response.

## Implementation notes

- Sandboxing: restrict `os`, `io`, `package`, and `debug` by default. The config gets the
  curated API + safe stdlib. Widen deliberately if there's demand.
- Keep Lua behind a module boundary such as `src/core/lua/`; services should not call into
  Lua directly. They consume validated config and broker commands.
- Payload validation: Lua commands to built-in channels must pass the schema check at the
  broker (M01-T04).
- YAML composition must be a thin bridge into the existing config parser. Avoid Lua modules
  that parse YAML independently; there should be one YAML feature set, one error style, and
  one path-safety policy.
- Do not use Lua to dynamically register subsystem channels in-process. New `ext.*` channels
  are a plugin concern (M10-T02).
- Threading: Lua config evaluation happens on daemon startup/reload. Event callbacks must
  marshal through the daemon's normal broker/main-loop rules; no service should be re-entered
  unsafely from Lua.

## Open questions

- Whether YAML and Lua are mutually exclusive config entry points or Lua can import YAML
  fragments. Lean: allow `shell.lua` to compose YAML fragments through the daemon loader if
  it stays small; choose either-or if it creates parser duplication or lifecycle complexity.
- Whether Lua event callbacks are v1 or v2. Lean: include a minimal subscription/command API
  because it is the ergonomic reason to choose Lua, but keep registration narrow.

## References

- M10-PLAN (Lua as config language, subprocess plugins as extension mechanism)
- M00-T03 (YAML config), M01-T02 (broker / socket transport), M01-T04 (typed schema)
- ziglua: https://github.com/natecraddock/ziglua
