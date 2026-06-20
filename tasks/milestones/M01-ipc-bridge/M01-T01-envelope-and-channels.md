---
id: M01-T01
title: Envelope schema & channel conventions
milestone: M01
status: done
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

- [x] Envelope documented (in this milestone's `PLAN.md` "Decisions" — already drafted v1).
- [x] Zig types: a tagged union or struct matching the envelope, with `std.json`
      (de)serialisation round-tripping cleanly.
- [x] Channel naming rules written down: dotted, service-first, lowercase; prefix-subscribe
      semantics (`hyprland.*`) defined.
- [x] Error envelope shape defined (code + message + optional correlation id).
- [x] Versioning policy: how `v` bumps and how unknown versions are handled.

## Implementation notes

- Keep `payload` opaque *at the envelope layer* (`std.json.Value` or raw slice); the
  **per-channel payload types are defined in the typed schema (M01-T04)**, not here. This task
  owns the envelope and channel-naming rules; M01-T04 owns the payload type system + codegen.
- Correlation `id`: UI-generated (monotonic counter or uuid); core echoes it on
  `reply`/`error`. Events carry no `id`.
- The channel registry is **generated from the M01-T04 schema** (which feeds the M11-T01
  reference doc) — not a hand-maintained table — so it can't drift.

## Resolution

- Envelope v1 is documented in `PLAN.md` and represented by `src/core/ipc/envelope.zig`.
- The envelope layer keeps `payload` as `std.json.Value`; typed payloads remain M01-T04's
  schema/codegen responsibility.
- Channel names are dotted, service-first, lowercase ASCII paths with optional trailing
  `.*` prefix-subscribe semantics.
- Error envelopes use `type: "error"`, echo the command correlation `id`, and carry
  `{ code, message }` in payload.
- Unknown envelope versions are rejected before routing. If a correlation id is present,
  the broker can reply with `unsupported_version`; otherwise it should log/drop.

## Open questions

- Binary payloads (tray pixmaps, notification images) use base64 in JSON for v1 simplicity.
  Revisit and consider a side channel if performance or memory overhead bites in M07/M08.

## References

- M01 `PLAN.md` Decisions (envelope draft)
- QuickShell reactive property model (research doc)
