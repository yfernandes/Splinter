# M10 — Extensibility

> Make the shell extendable **without modifying the core**. Three complementary mechanisms,
> all using the same typed IPC bus the UI uses — so there is no special extension path:
> the IPC socket *is* the extension API.

## Goal

Users and third parties can add behaviour, orchestrate systems, and control the daemon from
the command line — without recompiling, without forking, and without embedding foreign code
in the Zig core.

## Three extension surfaces (all IPC clients)

### 1. Out-of-process plugins
A subprocess (any language: Go, Python, shell, Zig…) connects to the daemon's IPC socket
and participates as a first-class bus citizen. It can add channels, react to events, register
commands, and maintain state — identically to what a built-in service module does, except
it runs in a separate process. The daemon discovers and spawns declared plugins at startup.

This is the **primary extension mechanism** — the open question from the original plan is
now settled. We chose out-of-process over embedded Lua runtime, native `.so`, and WASM because:
- Language-agnostic: no Zig required, no recompile.
- Strongest isolation: a crashing plugin cannot take down the daemon.
- Zero new IPC machinery: the M01 socket transport already supports this.
- Security model is natural: capabilities are declared in a manifest; the daemon only routes
  the channels a plugin declared.

### 2. Lua coordination scripts (`zig-shell-lua`)
A **standalone** `zig-shell-lua` binary (or library) that connects to the daemon as an IPC
client and provides Lua bindings onto the bus API: `subscribe`, `publish`, `command`,
`register_command`. Scripts use this to coordinate across multiple systems — "when I switch
to the coding workspace, tell Hyprland to change layout and tell Neovim to reload config."

Lua is the coordination/scripting layer. It is **not** embedded in the daemon. It talks the
same typed envelope protocol every other client talks. The ziglua binding is used to host
the Lua interpreter in the `zig-shell-lua` process.

### 3. CLI client (`shell-ctl`)
A thin one-shot IPC client: `shell-ctl dispatch workspace 3` sends one command to the daemon
and exits. This falls out naturally from a documented socket — it is not a special code path.
`shell-ctl` is the command-line face of the same IPC protocol.

## Scope

- **M10-T01** — `zig-shell-lua`: standalone Lua IPC client binary/library.
- **M10-T02** — Out-of-process plugin system: discovery, lifecycle, manifest, capability model.
- **M10-T03** — Lua programmatic config & extension recipes: YAML/Lua relationship + docs.
- **M10-T04** — `shell-ctl` CLI client: build, document, wire into the IPC socket.

## Decisions

- **Extension mechanism is out-of-process (socket).** Lua plugins, native `.so`, and WASM
  are not pursued. Rationale: isolation, language-agnostic, free from existing transport.
- **Lua is a scripting client, not a daemon runtime.** It runs in `zig-shell-lua`, a separate
  process, and talks IPC. It does not get embedded in the Zig core.
- **`shell-ctl` is a first-class deliverable**, not an afterthought. It validates that the IPC
  socket is usable from outside the daemon without any SDK, and it's immediately useful for
  users scripting their compositor setup from other tools (Hyprland binds, eww scripts, etc.).
- **Extension channels use an `ext.<plugin>.*` namespace.** Dynamically-added channels are
  segregated from built-in channels in the schema; they ship their own TypeScript types
  (`.d.ts`) so typed UI authors can opt in to them.
- **`ziglua`** is the selected Lua binding for `zig-shell-lua` (by `natecraddock`: safe Lua
  C API wrapper, compiles from source via Zig package manager, supports LuaJIT and standard Lua).

## Exit criteria

- [ ] A Lua script can subscribe to a real channel, react, and register a command — live,
      via `zig-shell-lua`, without touching the daemon source.
- [ ] An out-of-process plugin (any language) can add a new channel consumed by a UI widget,
      declared in config, no core edits.
- [ ] `shell-ctl dispatch <command> [args]` works from the terminal and from Hyprland binds.
- [ ] The capability/security model (what a plugin may access) is documented.
- [ ] `ext.*` channels have a TypeScript story so shell authors can type their plugin's API.
- [ ] The Lua-vs-YAML config relationship (M00-T03) is resolved and documented.

## Tasks

- [ ] M10-T01 — `zig-shell-lua`: Lua as external IPC client
- [ ] M10-T02 — Out-of-process plugin system (mechanism settled: socket)
- [ ] M10-T03 — Lua programmatic config & extension recipes
- [ ] M10-T04 — `shell-ctl` CLI client
