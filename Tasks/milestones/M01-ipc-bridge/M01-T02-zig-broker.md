---
id: M01-T02
title: Zig broker (pub/sub + request/reply + last-value cache)
milestone: M01
status: todo
priority: P0
estimate: L
depends_on: [M01-T01]
tags: [ipc, core]
---

## Objective

The in-core message router. Service modules publish events to channels and register command
handlers; the broker fans events to subscribers, routes commands to handlers, correlates
replies, and caches the last value per channel so new subscribers render immediately.

## Context

- This is the API every M03+ service module depends on. Its ergonomics determine how pleasant
  adding a feature is.
- Single-process, but services may run their own threads/loops (PipeWire thread loop,
  GLib main loop). The broker must define a clear threading contract.

## Acceptance criteria

- [ ] `publish(channel, payload)` — stores as last-value and pushes to all matching subs.
- [ ] `subscribe(channel)` / `unsubscribe(channel)` driven by inbound UI envelopes; exact
      and prefix (`svc.*`) matching.
- [ ] On subscribe, the cached last-value (if any) is replayed to that subscriber only.
- [ ] `registerCommand(channel, handlerFn)` — command envelopes routed to the handler;
      handler returns a payload → broker emits `reply` with the original `id`; handler error
      → `error` envelope.
- [ ] Threading contract documented: how a service thread hands a `publish` to the broker
      safely (e.g. marshal onto the GTK/GLib main loop via `g_idle_add`, or a lock-protected
      queue drained on the main loop).
- [ ] Unit tests for matching, caching, and reply correlation (transport-mocked).

## Implementation notes

- Keep the broker transport-agnostic: it takes an `outbound` sink (a fn pointer / interface)
  that M01-T03 wires to the WebKit relay. This makes it unit-testable without GTK.
- Last-value cache: a `StringHashMap(channel → serialized payload)`. Bound it / document
  which channels are cached (state channels yes; one-shot signals like "notification
  action invoked" maybe no — add a per-channel flag).
- Threading: GTK/WebKit calls must happen on the main loop. Simplest safe model: services
  push onto a thread-safe queue; a `g_idle_add`/main-loop tick drains it and calls the
  broker, which is therefore always touched from the main thread. Document this hard rule.

## Open questions

- Backpressure: if the UI is slow, do events coalesce per channel (keep latest) or queue?
  Coalescing per channel matches reactive state and bounds memory — lean that way.

## References

- depends on M01-T01 (envelope), feeds M01-T03 (transport), used by all of M03–M09
- QuickShell registry/listener patterns (research doc)
