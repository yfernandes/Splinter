# M01 — IPC Bridge

> The contract between the two halves of the project. Everything the web UI ever learns
> about the desktop, and every action it ever takes, flows through this bus. Get the
> envelope and the transport abstraction right and every later milestone is "just" another
> channel.

## Goal

A bidirectional, **fully type-safe** JSON-message bus connecting the Zig core and the
TypeScript UI, with: a versioned envelope, a pub/sub model (UI subscribes to channels, core
pushes events), a request/reply model (UI sends commands, core replies), a transport
abstraction with a working transport, a single typed schema that generates TS types and
backs Zig validation, and a typed client library.

## Scope

- The **message envelope** schema and the channel naming scheme.
- The **typed schema** (source of truth) + **TS codegen** so every channel/command payload is
  statically checked on both sides.
- A **broker** in Zig: tracks subscriptions, fans events out, routes commands to handlers,
  correlates replies.
- A **transport interface** + the first concrete transport (WebKit message handler relay).
- The **TypeScript client library** the UI imports.
- The **Zig publish/handle API** that service modules use.

## Why IPC, not FFI (the core principle)

The UI must never call a Zig function or touch a GObject. It speaks JSON. This buys us: a UI
that runs in a normal browser against a mock core (hot reload, devtools, fast iteration); a
clean security boundary; and total freedom to rewrite either half. The *transport* may be
in-process (WebKit bridge) — but the *semantics* are always message passing.

## Decisions

- **Envelope (v1):**
  ```json
  { "v": 1, "type": "subscribe|unsubscribe|event|command|reply|error",
    "id": "<correlation id, for command/reply/error>",
    "channel": "<dotted channel name>",
    "payload": { } }
  ```
- **Channels are dotted, service-first:** `hyprland.workspaces`, `audio.sink.default`,
  `power.battery`, `network.wifi.aps`. Subscriptions may be exact or prefix (`hyprland.*`).
- **Event delivery is last-value-cached:** on subscribe, the core immediately replays the
  current value of the channel (so the UI renders without waiting for the next change).
- **Transport is abstracted** behind a Zig interface; the WebKit relay is transport #1, a
  socket transport (for browser dev / out-of-process UI) is a later option (M01-T05 / M02).
- **Type safety is non-negotiable:** one schema is the source of truth (leaning toward Zig
  types as canonical, generating TS), so `channel`/`payload` mismatches fail to compile in the
  UI and are rejected at the Zig broker. The UI is written in TypeScript. See M01-T04.

## Exit criteria

- [ ] A round trip works end to end: UI subscribes to a test channel, core pushes events,
      UI renders them; UI sends a command, core replies, UI shows the reply.
- [ ] Envelope schema documented and versioned; unknown `type`/`v` rejected gracefully.
- [ ] Adding a new channel from a service module is a few lines and touches no transport
      and no `shell.c` code.
- [ ] The TS client exposes typed `subscribe(channel, cb)`, `command(channel, payload) →
      Promise` — a wrong channel or payload is a compile-time error.
- [ ] Generated TS types are verified in-sync with the schema source (drift fails the build).

## Tasks

- [ ] M01-T01 — Envelope schema & channel conventions
- [ ] M01-T02 — Zig broker (pub/sub + request/reply + last-value cache)
- [ ] M01-T03 — WebKit message-handler transport (the seam relay)
- [ ] M01-T04 — Typed schema registry & TypeScript codegen
- [ ] M01-T05 — TypeScript client library
