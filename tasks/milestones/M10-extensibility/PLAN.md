# M10 — Extensibility

> Make the shell configurable and extendable **without modifying the core**. Lua is the
> programmatic config layer; subprocess plugins and `shell-ctl` use the same typed IPC bus
> the UI uses. The daemon owns the real state either way.

## Goal

Users can configure behaviour with Lua, third parties can add capabilities through
out-of-process plugins, and scripts can control the daemon from the command line — without
recompiling, without forking, and without giving foreign code access to Zig internals.

## Three extension surfaces

### 1. Lua programmatic config (`shell.lua`)
A daemon-hosted Lua VM evaluates user config, following the Neovim / AwesomeWM / WezTerm /
Hyprland pattern: users get variables, functions, conditionals, and small bits of glue
logic without zig-shell inventing a bespoke dynamic config DSL.

Lua sees a curated API surface, not Zig internals. It can return config tables, read selected
state, subscribe to selected events, and issue commands through the same broker concepts the
UI uses. The daemon remains the authority: config output is validated into the same typed
`Config` struct as YAML, commands still go through the broker, and subsystem state remains
owned by Zig service modules.

Lua is therefore **config-as-code and coordination**, not the primary plugin runtime and not
a systems layer. Bad config can fail to load or be rejected by validation; it should not be
able to corrupt daemon state.

### 2. Out-of-process plugins
A subprocess (any language: Go, Python, shell, Zig…) connects to the daemon's IPC socket
and participates as a first-class bus citizen. It can add channels, react to events, register
commands, and maintain state — identically to what a built-in service module does, except
it runs in a separate process. The daemon discovers and spawns declared plugins at startup.

This is the **primary mechanism for adding new external capabilities** — the open question
from the original plan is now settled. We chose out-of-process plugins over Lua plugins,
native `.so`, and WASM because:
- Language-agnostic: no Zig required, no recompile.
- Strongest isolation: a crashing plugin cannot take down the daemon.
- Zero new IPC machinery: the M01 socket transport already supports this.
- Security model is natural: capabilities are declared in a manifest; the daemon only routes
  the channels a plugin declared.

### 3. CLI client (`shell-ctl`)
A thin one-shot IPC client: `shell-ctl dispatch workspace 3` sends one command to the daemon
and exits. This falls out naturally from a documented socket — it is not a special code path.
`shell-ctl` is the command-line face of the same IPC protocol.

## Scope

- **M10-T01** — daemon-hosted Lua config VM and curated Lua API.
- **M10-T02** — Out-of-process plugin system: discovery, lifecycle, manifest, capability model.
- **M10-T03** — Lua config recipes and extension recipes: YAML/Lua relationship + docs.
- **M10-T04** — `shell-ctl` CLI client: build, document, wire into the IPC socket.

## Decisions

- **Extension mechanism is out-of-process (socket).** Lua plugins, native `.so`, and WASM
  are not pursued. Rationale: isolation, language-agnostic, free from existing transport.
- **Lua is a config language, not the plugin runtime.** The daemon may embed a Lua VM to
  evaluate `shell.lua` and expose a narrow config/coordination API, but Lua does not get
  direct access to Zig internals or become the mechanism for adding subsystem services.
- **YAML remains the simple declarative path.** Lua is the escape hatch for dynamic config:
  conditionals, variables, helper functions, and coordination hooks. Both paths must produce
  the same validated config model.
- **Lua may compose YAML fragments, but only through the daemon's one YAML loader.** The nice
  target is `shell.lua` requiring/importing small YAML files so users can keep declarative
  sections declarative and write Lua only where it earns its keep. Do not introduce a second
  YAML parser or separate YAML semantics inside Lua; if this becomes implementation spaghetti,
  fall back to mutually exclusive `config.yaml` or `shell.lua`.
- **`shell-ctl` is a first-class deliverable**, not an afterthought. It validates that the IPC
  socket is usable from outside the daemon without any SDK, and it's immediately useful for
  users scripting their compositor setup from other tools (Hyprland binds, eww scripts, etc.).
- **Extension channels use an `ext.<plugin>.*` namespace.** Dynamically-added channels are
  segregated from built-in channels in the schema; they ship their own TypeScript types
  (`.d.ts`) so typed UI authors can opt in to them.
- **`ziglua`** is the selected Lua binding for the config VM (by `natecraddock`: safe Lua
  C API wrapper, compiles from source via Zig package manager, supports LuaJIT and standard Lua).

## Exit criteria

- [ ] `shell.lua` can produce validated daemon config and use a curated Lua API for selected
      state reads, subscriptions, and commands without reaching Zig internals.
- [ ] An out-of-process plugin (any language) can add a new channel consumed by a UI widget,
      declared in config, no core edits.
- [ ] `shell-ctl dispatch <command> [args]` works from the terminal and from Hyprland binds.
- [ ] The capability/security model (what a plugin may access) is documented.
- [ ] `ext.*` channels have a TypeScript story so shell authors can type their plugin's API.
- [ ] The Lua-vs-YAML config relationship (M00-T03) is resolved and documented.

## Tasks

- [x] M10-T01 — Lua config VM and curated daemon API
- [x] M10-T02 — Out-of-process plugin system (mechanism settled: socket)
- [ ] M10-T03 — Lua config & extension recipes
- [ ] M10-T04 — `shell-ctl` CLI client
