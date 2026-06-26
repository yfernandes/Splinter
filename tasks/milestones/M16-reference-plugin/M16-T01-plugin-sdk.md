---
id: M16-T01
title: Plugin SDK & protocol formalization
milestone: M16
status: todo
priority: P0
estimate: M
depends_on: [M10-T01]
tags: [plugin, ipc, sdk, protocol]
---

## Objective

Harden and document the out-of-process plugin protocol so a developer can write a plugin
in any language by following a single spec, and provide a Zig helper library
(`plugins/lib/`) that handles the boilerplate — socket connect, envelope framing,
registration handshake, reconnect loop, config read — so plugin authors focus on their
service logic.

## Context

M10 specifies that subprocess plugins connect to the daemon socket and exchange the same
typed envelope format as the UI. The protocol exists in design but has not been hardened
into a public contract. This task produces that contract and a reusable Zig foundation for
plugins in this repo.

Before this task, writing a plugin requires reading the daemon source to understand the
handshake. After this task, a developer reads a spec and copies a template.

## Acceptance criteria

- [ ] `docs/plugin-protocol.md` describes:
  - Socket path resolution (`$ZIG_SHELL_SOCKET` env var, fallback `$XDG_RUNTIME_DIR/zig-shell.sock`).
  - Connection lifecycle: connect → send `plugin.register` → receive `plugin.registered` or
    `plugin.error` → exchange events/commands → detect disconnect → reconnect with backoff.
  - `plugin.register` envelope fields: `id`, `version`, `channels[]` (with direction and
    event schema), `commands[]` (with param/reply schema).
  - Envelope framing: length-prefixed JSON (same as the UI protocol).
  - Config access: `plugin.getConfig({ key })` / `plugin.subscribeConfig({ key })` commands
    the daemon handles.
  - Error handling: unknown channel, schema mismatch, rate limiting.
- [ ] `plugins/lib/plugin.zig` provides:
  - `Plugin` struct: `init`, `deinit`, `connect`, `reconnectLoop`, `publish`, `sendReply`.
  - `ConfigReader`: `get(key)` (blocking), `subscribe(key, callback)` (async).
  - `CommandHandler`: register a handler fn per command name.
- [ ] A `plugins/template/` directory with a minimal skeleton plugin that compiles and
      connects to the daemon, publishing a single `hello.ping` event every 5 seconds.
- [ ] Integration test: daemon starts, template plugin connects, daemon routes
      `hello.ping` to a subscribed UI, plugin disconnects cleanly.

## Implementation notes

The reconnect loop should use exponential backoff: 1 s → 2 s → 4 s → … capped at 30 s.
Reset the backoff counter on a successful `plugin.registered` response.

Envelope framing: 4-byte big-endian length prefix followed by UTF-8 JSON. Same framing used
by the UI WebKit message channel — consistency means the broker needs no special plugin path.

Config bridge: the daemon exposes `plugin.getConfig` as a synchronous-style command/reply.
The plugin library wraps this into a blocking call using a condition variable so plugin code
can read config at startup without async boilerplate.

The template plugin is a good integration test target: start daemon, start template, assert
the event arrives at a test subscriber. This tests the full plugin lifecycle without needing
a real service.

## Open questions

- Should the plugin protocol version be a semver string or an integer? Semver is more
  expressive but overkill for an in-house protocol for now.
- Should `plugin.register` be fire-and-forget (no reply) or require acknowledgement?
  Requiring a reply (current design) lets the daemon signal schema mismatches before the
  plugin starts publishing.

## References

- `tasks/milestones/M10-extensibility/` — original plugin protocol design
- `src/core/broker.zig` (or equivalent) — routing logic the plugin connects to
- `sdk/lib/` — TypeScript SDK (analogous structure for the plugin lib)
- `docs/` — target location for `plugin-protocol.md`
