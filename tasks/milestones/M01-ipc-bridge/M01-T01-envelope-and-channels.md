---
id: M01-T01
title: Envelope schema & channel conventions
milestone: M01
status: todo
priority: P0
estimate: S
depends_on: [M00-T02]
tags: [ipc, protocol]
---

## Objective

Define and document the wire format every message uses, and the naming scheme for channels.
This is the spec all later work conforms to; freezing it early prevents churn across a dozen
service modules.

## Context

- The bus carries both pub/sub (events) and request/reply (commands). One envelope serves
  both, discriminated by `type`.
- Mirrors QuickShell's reactive-property model, but explicit and serialised.

## Acceptance criteria

- [ ] Envelope documented (in this milestone's `PLAN.md` "Decisions" — already drafted v1).
- [ ] Zig types: a tagged union or struct matching the envelope, with `std.json`
      (de)serialisation round-tripping cleanly.
- [ ] Channel naming rules written down: dotted, service-first, lowercase; prefix-subscribe
      semantics (`hyprland.*`) defined.
- [ ] Error envelope shape defined (code + message + optional correlation id).
- [ ] Versioning policy: how `v` bumps and how unknown versions are handled.

## Implementation notes

- Keep `payload` opaque *at the envelope layer* (`std.json.Value` or raw slice); the
  **per-channel payload types are defined in the typed schema (M01-T04)**, not here. This task
  owns the envelope and channel-naming rules; M01-T04 owns the payload type system + codegen.
- Correlation `id`: UI-generated (monotonic counter or uuid); core echoes it on
  `reply`/`error`. Events carry no `id`.
- The channel registry is **generated from the M01-T04 schema** (which feeds the M11-T01
  reference doc) — not a hand-maintained table — so it can't drift.

## Open questions

- Binary payloads (tray pixmaps, notification images) — base64 in JSON, or a side channel?
  Lean base64 for v1 simplicity; revisit if perf bites (M07).

## References

- M01 `PLAN.md` Decisions (envelope draft)
- QuickShell reactive property model (research doc)
