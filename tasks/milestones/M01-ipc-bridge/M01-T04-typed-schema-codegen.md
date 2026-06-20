---
id: M01-T04
title: Typed schema registry & TypeScript codegen
milestone: M01
status: todo
priority: P0
estimate: L
depends_on: [M01-T01]
tags: [ipc, typesafety, codegen, dx]
---

## Objective

Make the Zig↔TS boundary **fully type-safe**: a single source of truth describing every
channel and command — its direction, and the exact type of its payload (and reply) — from
which we generate TypeScript types for the UI and use the same definitions in Zig. A message
that doesn't typecheck cannot be sent from either side.

## Context

- Master decision #2: the IPC boundary is fully type-safe; the UI is TypeScript.
- M01-T01 defines the envelope and channel naming; this task defines the *payload types per
  channel* and the generation pipeline. Without it, channel payloads are stringly-typed and
  drift between core and UI as services accrete (M03–M10).
- This is also the backbone of the channel/command reference doc (M11-T01) — docs generate
  from the same source.

## Acceptance criteria

- [ ] One **source of truth** for the schema: each channel/command declared once with its
      direction (event ↑ / command ↓ + reply) and payload type. (See open question on where
      it lives.)
- [ ] A generator emits `.d.ts`/`.ts` with: a channel→payload map, a command→(args, reply)
      map, and the typed envelope — consumed by the M01-T05 client so `subscribe`/`command`
      are statically checked.
- [ ] The **Zig** side uses the same definitions to (de)serialise and to reject unknown or
      mistyped channels/payloads at the broker boundary.
- [ ] Generation runs in `zig build` (e.g. `zig build ipc-types`); output lands where the UI
      imports it.
- [ ] A service module adding a channel declares its payload type in **one** place and gets
      both Zig validation and TS types — no hand-written duplication.
- [ ] CI/check: generated TS is verified in-sync with the source (drift fails the build).

## Implementation notes

- Likely cleanest source of truth: **Zig structs/enums as the canonical schema**, generating
  TS from them (Zig has compile-time reflection via `@typeInfo` to walk types) — keeps the
  core authoritative and avoids a separate IDL. Evaluate this vs a neutral IDL (e.g. a small
  schema file) that generates *both* Zig and TS.
- TS mapping: a discriminated union keyed by `channel`, plus conditional-type helpers
  (`PayloadOf<C>`, `ArgsOf<C>`, `ReplyOf<C>`) so the client API in M01-T05 is ergonomic.
- Keep payloads JSON-representable (the wire format); document the Zig↔JSON↔TS type mapping
  (e.g. `u64` → `number` caveats, optionals, byte arrays as base64 per M01-T01).
- Don't over-engineer v1: cover the channels the walking skeleton needs (Hyprland), prove the
  pipeline end to end, then let services add types as they land.

## Open questions

- **Where the schema lives:** (a) Zig types as canonical → generate TS (reflection); (b) a
  neutral IDL → generate both; (c) a TS source → generate Zig. Lean (a) — the core is the
  authority and Zig comptime can walk types — but confirm the reflection ergonomics are
  tolerable before committing.
  * **Research Findings:** Automated binding tools like **`zbind`** (by `nelipuu`) exist to generate TS types, but they are designed to bridge function-call FFI or Wasm memory. Since this project utilizes a JSON-over-IPC transport (not direct FFI), a custom Zig codegen tool (using `@typeInfo` compile-time reflection to output `.ts` interfaces directly) is the most standard and clean approach (Option a). It keeps Zig as the source of truth, requires no extra dependencies, and integrates seamlessly into `zig build`.
- Whether to also emit JSON Schema for runtime validation / third-party plugins (M10).

## References

- master README §2 decision #2 (type-safe IPC), M01-T01 (envelope/channels)
- feeds M01-T05 (typed client), M11-T01 (generated channel reference)
