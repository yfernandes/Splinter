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
  `payload` is opaque at the envelope layer; channel-specific payload types are owned by
  the generated schema in M01-T04.
- **Channels are dotted, service-first:** `hyprland.workspaces`, `audio.sink.default`,
  `power.battery`, `network.wifi.aps`. Subscriptions may be exact or prefix (`hyprland.*`).
  Channel names are lowercase ASCII segments separated by dots; segments may contain
  digits and hyphens after the first character. Prefix subscriptions use a single trailing
  `.*` segment and match all channels below that service prefix.
- **Errors use the same envelope:** `type: "error"` carries the original command `id` and
  a payload shaped as `{ "code": "<machine-readable code>", "message": "<human text>" }`.
  Error codes are lowercase snake-case strings; `unsupported_version`, `unknown_channel`,
  `unknown_command`, `invalid_payload`, `bad_request`, and `internal` are reserved for v1.
- **Versioning:** `v: 1` is the only accepted version for M01. Unknown versions are rejected
  before routing with an `unsupported_version` error when a reply can be correlated, or
  logged/dropped when no correlation id exists. Compatible additions may add optional fields
  or payload members under the same `v`; breaking envelope changes bump `v`.
- **Event delivery is last-value-cached:** on subscribe, the core immediately replays the
  current value of the channel (so the UI renders without waiting for the next change).
- **Binary payloads:** v1 encodes binary blobs as base64 inside JSON payloads for simplicity.
  Revisit this and consider a side channel if tray pixmaps, notification images, or
  screencopy traffic make JSON/base64 overhead visible in practice.
- **Broker delivery queue:** M01-T02 uses a simple FIFO outbound queue of serialized
  envelopes. It does not coalesce repeated state updates yet; if slow UI delivery makes the
  queue grow or causes stale redraw work, revisit this and coalesce queued events by channel.
- **Threading contract:** the broker is main-loop-owned. Service threads must not call it
  directly; they enqueue work onto a lock-protected pending queue and wake the GLib main loop
  (for example with `g_idle_add`). The main loop drains that pending work and calls
  `publish`/command handlers, so all transport sends and broker state mutation stay on one
  thread.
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

- [x] M01-T01 — Envelope schema & channel conventions
- [x] M01-T02 — Zig broker (pub/sub + request/reply + last-value cache)
- [x] M01-T03 — WebKit message-handler transport (the seam relay)
- [x] M01-T04 — Typed schema registry & TypeScript codegen
- [ ] M01-T05 — TypeScript client library
