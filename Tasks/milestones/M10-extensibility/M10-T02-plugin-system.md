---
id: M10-T02
title: Plugin system (mechanism + lifecycle + isolation)
milestone: M10
status: todo
priority: P1
estimate: XL
depends_on: [M01-T02, M01-T04, M10-T01]
tags: [plugins, extensibility, architecture, security]
---

## Objective

A built-in plugin system that lets packaged extensions add capabilities to the core — new
channels, commands, even whole services — discovered and loaded at runtime, with no core
recompile. **The loading mechanism itself is an open design question this task must resolve.**

## Context

- The user wants a built-in plugin system but explicitly left the "how" open. This task is
  the design + first implementation.
- M10 decision: extensions are first-class *bus* citizens — they talk through the typed IPC
  bus (M01), not core internals — which constrains and simplifies whatever mechanism we pick.
- Lua plugins (M10-T01) are one candidate mechanism; this task decides the overall model.

## Acceptance criteria

- [ ] A decision record selecting the plugin mechanism(s) with rationale and trade-offs
      (see open question — this is the headline deliverable).
- [ ] Plugin discovery + manifest: where plugins live, how they declare identity, version,
      and the channels/commands/capabilities they provide and require.
- [ ] Lifecycle: load, init, start, stop, unload; failure isolation (a crashing/throwing
      plugin must not take down the core).
- [ ] Capability/security model: what a plugin may access (which bus channels, filesystem,
      D-Bus, network) — least-privilege by default, documented.
- [ ] Versioning/compat: plugins target a stated core/bus-schema version; mismatches are
      detected and reported, not silently broken.
- [ ] A reference plugin demonstrates adding a channel that a UI widget consumes, installed by
      config with zero core edits.

## Implementation notes

- Lean on the M01 **transport abstraction**: an out-of-process plugin model is nearly free if
  the bus already supports a socket transport — any-language plugins connect like a second UI.
  Weigh that against in-process speed (Lua / native `.so`).
- Dynamically-added channels need a typing story (see M10-T01) — `ext.<plugin>.*` namespace,
  optionally shipping their own `.d.ts` so typed UIs can opt in.
- Security is real here: a plugin model is an attack surface. Whatever the mechanism, default
  to least privilege and make capabilities explicit in the manifest. Flag for security review.

## Open questions

- **The mechanism (central question):** Lua plugins vs out-of-process (socket, any language)
  vs native `.so` (C ABI, `dlopen`) vs WASM — or a tiered combination (e.g. Lua + scripts for
  light extension, out-of-process for heavy/untrusted, native for trusted performance). No
  pre-commitment; produce the decision record here.
- Hot-load/unload at runtime vs load-at-startup-only for v1.
- Distribution/registry for sharing plugins — out of scope for v1, note as future.

## References

- master README §2 (extensibility), M10 `PLAN.md` (mechanism candidates), M01 (bus/transport,
  typed schema), M10-T01 (Lua as one mechanism)
