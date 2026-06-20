---
id: M10-T01
title: Embed Lua runtime & scripting API
milestone: M10
status: todo
priority: P1
estimate: L
depends_on: [M01-T02, M03-T02]
tags: [lua, scripting, extensibility]
---

## Objective

Embed a Lua interpreter in the core and expose a clean, safe Lua API onto the IPC bus, so
behaviour can be scripted live: subscribe to channels, react to events, publish events, and
register commands — all without recompiling the daemon.

## Context

- Lua is the chosen scripting language. The bus (M01) and at least one real service (M03) must
  exist so scripts have something to react to.
- Scripts are extensions, so per the M10 decision they interact through the *same typed bus*
  as the UI, not core internals.

## Acceptance criteria

- [ ] A vetted Lua binding is integrated (evaluate `ziglua`/`zlua` or binding `liblua` via
      `cImport`); choice and rationale recorded.
      * **Choice/Rationale:** **`ziglua`** (by `natecraddock`) is the selected library. It provides a robust, safe wrapper for the Lua C API, compiles from source directly via the Zig package manager, and supports multiple Lua versions (including LuaJIT and standard Lua). This resolves the C linkage and cross-compilation concerns natively.
- [ ] A Lua runtime is created at startup; user scripts are discovered (e.g.
      `$XDG_CONFIG_HOME/zig-shell/scripts/` or per config).
- [ ] Lua API onto the bus: `subscribe(channel, fn)`, `publish(channel, payload)`,
      `command(channel, args) -> reply`, `register_command(channel, fn)`.
- [ ] Lua tables ↔ bus payloads convert cleanly (respecting the JSON-representable shapes the
      typed schema uses).
- [ ] Errors in a script are caught, logged with script context, and don't crash the daemon.
- [ ] Script execution respects the M01-T02 threading rule (runs on / marshals to the main
      loop).
- [ ] A reload mechanism (re-source scripts) for the dev loop.

## Implementation notes

- Sandboxing: decide what stdlib a script gets (`os`, `io`, `package` are risky). Start
  restricted; widen deliberately. This also previews the plugin capability model (M10-T02).
- Keep the Lua↔bus bridge thin and typed at the edges; a script publishing to a channel
  should be validated against the schema (M01-T04) so scripts can't inject malformed events.
- A script registering a command/channel effectively *adds to the schema at runtime* — define
  how dynamically-added channels appear to the typed UI (likely an "untyped/extension"
  namespace, e.g. `ext.<name>.*`). Note this for M01-T04 / M10-T02.

## Open questions

- One shared Lua state vs one per script — isolation vs sharing helpers. Lean per-script
  states with a shared, read-only helper library; confirm.
- How dynamically-registered (`ext.*`) channels reconcile with the compile-time typed schema
  for the UI — generate types on the fly, or treat `ext.*` as loosely-typed in the client.

## References

- master README §2 (Lua, extensibility), M01-T02 (broker/threading), M01-T04 (schema), M03-T02
