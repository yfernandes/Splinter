---
id: M10-T02
title: Out-of-process plugin system (mechanism settled)
milestone: M10
status: todo
priority: P1
estimate: L
depends_on: [M01-T02, M01-T04]
tags: [plugins, extensibility, architecture, security]
---

## Objective

A plugin system where packaged extensions connect to the daemon as out-of-process IPC clients
(any language), add channels/commands, and run in their own process lifecycle — with no core
recompile and no ability to reach daemon internals. **The loading mechanism is settled: out-of-
process over the M01 IPC socket.**

## Context

- The mechanism decision (formerly an open question in M10-PLAN) is now closed:
  **out-of-process subprocess plugins over the IPC socket.** Rationale: language-agnostic (a
  plugin can be Go, Python, shell, Zig, anything), strongest isolation (crash doesn't take down
  the daemon), and costs nothing new — the M01 socket transport already supports it.
- Lua plugins, native `.so` (dlopen), and WASM are **not** pursued. They either compromise
  isolation, require embedding a runtime in the daemon, or add complexity without proportional
  benefit.
- A plugin is a subprocess that the daemon spawns (or that connects independently). It speaks
  the same typed envelope protocol as the UI bundle.

## Acceptance criteria

- [ ] **Plugin manifest format:** a config-declared plugin specifies a binary, args, declared
      channels/commands it provides, and capability claims (which built-in channels it needs
      to subscribe to or issue commands on).
- [ ] **Daemon discovers and spawns declared plugins** at startup (from config); output is
      captured and surfaced in daemon logs.
- [ ] **Lifecycle:** start → running → stop; failure isolation (a crashed plugin is logged and
      reported; the daemon continues and optionally restarts the plugin).
- [ ] **Capability model:** the broker only routes to a plugin the channels it declared in its
      manifest. Undeclared subscriptions are rejected at connect time.
- [ ] **`ext.<plugin>.*` namespace:** channels a plugin registers appear under this prefix;
      the broker enforces the prefix matches the manifest identity.
- [ ] **TypeScript typing story:** a plugin can ship a `.d.ts` file declaring its `ext.*`
      channel payload types; the M11 SDK distribution process includes plugin type packages.
- [ ] **Versioning:** a manifest declares the minimum core/bus-schema version it requires;
      mismatch is detected at load and reported, not silently broken.
- [ ] **Reference plugin:** demonstrates adding a channel that a UI widget consumes, installed
      by config, zero core edits. May be any language — lean: a small Python script as proof
      of the language-agnostic claim.

## Implementation notes

- At connect time, the plugin sends an `IdentifyPlugin` handshake with manifest data. The
  broker verifies the declared capabilities and sets up routing accordingly.
- A plugin can be an always-on daemon process or a one-shot command — both patterns should
  work; the lifecycle model should handle both gracefully.
- Hot-load at runtime is a v2 concern. V1: load-at-startup-only is fine.
- Distribution/registry for sharing plugins is out of scope. Manifest + binary is the unit
  of distribution in v1.

## Open questions

- Whether the daemon *spawns* plugins (daemon is the parent) or plugins *connect independently*
  (daemon listens, plugin dials). Lean: daemon spawns declared plugins for lifecycle management;
  independent connection is also allowed for dev/testing convenience.
- Unix socket vs TCP for the IPC transport — lean Unix socket (no exposure by default), but
  TCP should be easy to enable for remote/container use cases.

## References

- M10-PLAN (mechanism decision and rationale)
- M01-T02 (broker / socket transport), M01-T04 (typed schema + `ext.*` namespace)
- M10-T01 (`zig-shell-lua` follows the same out-of-process model as a reference)
- M10-T04 (`shell-ctl` is also a socket client — simpler version of the same protocol)
