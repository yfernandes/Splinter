# M10 — Extensibility (Lua scripting + plugin system)

> Make the shell extendable **without modifying the core**. Two complementary mechanisms: an
> embedded **Lua** runtime for scripting/dynamic behaviour, and a **plugin system** for
> packaged extensions. The plugin mechanism's "how" is deliberately an open question — this
> milestone is where we answer it.

## Goal

Users and third parties can add behaviour — new widgets' data sources, reactions to events,
new channels/commands, even new "services" — by writing Lua or dropping in a plugin, with no
core recompile and no core patch.

## Scope

- **Embed Lua:** a vetted Lua binding, a sandboxed runtime, and a Lua API onto the IPC bus
  (subscribe to channels, publish events, register commands, call services).
- **Plugin system:** discovery, loading, lifecycle, isolation, and the capability surface a
  plugin gets — *with the loading mechanism itself left open* (see decisions).
- **Lua as programmatic config:** optionally let Lua compute/augment the static YAML config
  (M00-T03), resolving how the two relate.

## Why this milestone exists late

Extensibility is only meaningful once there's something to extend: the bus (M01), real
channels/commands from services (M03–M07), and the typed schema (M01-T04) that plugins must
respect. Building it earlier would be designing against a moving target.

## Decisions

- **Lua is the scripting language** (the user's choice). Use a good-quality binding rather
  than hand-rolling (e.g. evaluate `ziglua`/`zlua`); record the pick.
- **Extensions are first-class bus citizens.** Whatever the plugin mechanism, an extension
  interacts through the *same typed IPC bus* as the UI — it doesn't get to reach into core
  internals. This bounds the blast radius and reuses M01.
- **OPEN — the plugin mechanism itself.** Candidates (not yet chosen):
  1. **Lua plugins** — packaged Lua modules loaded by the embedded runtime.
  2. **Out-of-process plugins** — any language, connect to the bus over a socket transport
     (M01 transport abstraction makes this cheap); strongest isolation, language-agnostic.
  3. **Native dynamic plugins** — `.so` with a C ABI `dlopen`'d into the core; fastest,
     least safe.
  4. **WASM** — sandboxed, portable; heavier to host.
  This is the central question of M10-T02; do not pre-commit.

## Exit criteria

- [ ] A Lua script can subscribe to a real channel, react, and publish/registers a command —
      live, without recompiling the core.
- [ ] A plugin (whatever the chosen mechanism) can add a new channel/command consumed by a
      UI widget, dropped in by config, no core changes.
- [ ] The extension capability/security model is documented (what an extension can and can't
      reach).
- [ ] The Lua-vs-YAML config relationship (M00-T03) is resolved and documented.

## Tasks

- [ ] M10-T01 — Embed Lua runtime & scripting API
- [ ] M10-T02 — Plugin system (mechanism + lifecycle + isolation)
- [ ] M10-T03 — Lua programmatic config & extension recipes
