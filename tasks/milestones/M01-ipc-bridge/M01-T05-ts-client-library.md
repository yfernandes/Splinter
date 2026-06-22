---
id: M01-T05
title: TypeScript client library
milestone: M01
status: done
priority: P0
estimate: M
depends_on: [M01-T03, M01-T04]
tags: [ipc, frontend, typescript]
---

## Objective

The **TypeScript SDK** that shell authors import into their own UI bundles to talk to the
zig-shell core. It hides the transport, the envelope, and correlation bookkeeping behind a
clean, **fully-typed**, framework-agnostic API (using the generated types from M01-T04),
and includes a mock mode so shell authors can develop their UI in a plain browser with no
daemon running. This is a **public library** — its API surface is a stability contract for
downstream shell authors.

## Context

- Every shell author's widget builds on this. Its API shapes how shell authors think about
  the bus, so it must feel native to web developers (promises, callbacks, no GObject smell)
  and give them autocomplete + compile-time errors on channels and payloads.
- zig-shell is a **framework**: shell authors run `zig-shell <path-to-bundle>` with their
  own UI bundle. This library is what those bundles import. The `shell/` directory in this repo
  is the reference/test harness, not "the shell".
- The transport underneath is the WebKit relay (M01-T03): JS→core via
  `webkit.messageHandlers.core.postMessage`, core→JS via a global dispatch hook
  (`window.__zigShellInbound`).
- Types come from the generated schema (M01-T04) — this library is where they meet the
  runtime so that `subscribe`/`command` are statically checked.

## Acceptance criteria

- [x] Generic-typed API: `subscribe<C>(channel: C, cb: (p: PayloadOf<C>) => void)` and
      `command<C>(channel: C, payload: ArgsOf<C>): Promise<ReplyOf<C>>`, where `C` is a
      channel literal from the generated types — wrong channel or payload is a compile error.
- [x] `subscribe` callback fires on each event and once immediately with the cached
      last-value (delivered by the core on subscribe).
- [x] `command` resolves on `reply`, rejects on `error` or timeout, using correlation ids.
- [x] Prefix subscriptions (`hyprland.*`) supported, mirroring the broker (typed as a union).
- [x] Inbound dispatch hook installed (`window.__zigShellInbound`) that demuxes events vs
      replies and routes them.
- [x] **Mock mode:** when no core transport is present (running in a browser), the client
      loads a fixtures module so widgets render with fake data. Toggle via env/flag.
- [x] Reconnection/handshake: a `ready` exchange so the UI knows the bus is live; document
      behaviour if the relay isn't ready at first paint.
- [x] Shipped as a TypeScript ES module under `sdk/lib/`; the build/typecheck step is
      documented (and must stay light — see M02-T02 dev workflow).

## Implementation notes

- Keep it framework-agnostic (plain TS). A thin reactive helper (a `Store` that wraps
  `subscribe`) can come with it, but don't marry the UI to a framework here — that's an M02
  convention choice.
- Correlation: monotonic counter; `Map<id, {resolve, reject, timer}>`.
- Runtime ↔ types: the generated types (M01-T04) are compile-time only; for defense, optional
  runtime validation of inbound payloads against the schema can be toggled in dev builds.
- Mock mode is the payoff of "IPC not FFI": fixtures are just recorded event envelopes per
  channel, and they can be **typed** by the same generated definitions so fixtures can't drift
  from the real schema.

## Open questions

- Observable/signal abstraction vs raw callbacks as the *blessed* pattern — defer the
  opinionated choice to M02's widget conventions; ship raw callbacks + a minimal store here.
- How much TS build tooling to require (tsc only? esbuild? none via JSDoc types?) — keep it
  minimal; decide alongside M02-T02.

## References

- depends on M01-T03 (transport hooks) and M01-T04 (generated types)
- consumed by all M02 widgets
