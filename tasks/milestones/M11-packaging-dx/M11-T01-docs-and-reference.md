---
id: M11-T01
title: Config schema, channel/command reference & docs
milestone: M11
status: todo
priority: P1
estimate: M
depends_on: [M02-T04]
tags: [docs, config, dx]
---

## Objective

The reference documentation a third party needs: the full config schema, and the complete
catalogue of bus channels and commands (payload schemas included) — the public API of the
shell.

## Context

- Config grows across M00–M10 as each service adds options (and Lua/plugins add more);
  channels grow per service. Without a maintained reference, UI authors are reverse-
  engineering the core.
- M01-T04 made a typed schema the source of truth; this task surfaces it as human docs.

## Acceptance criteria

- [ ] Documented config schema with every option, default, and which service consumes it.
- [ ] A single channel/command reference: per channel, the payload schema and which service
      owns it; per command, request/reply shapes.
- [ ] Each existing service task's payloads are reflected here (cross-check M03–M09, plus
      the `ext.*` extension channels from M10).
- [ ] A "build your first bar" guide tying config + UI + bus together end to end.
- [ ] Decide maintenance model — but strongly prefer generation (M01-T04 already makes the
      schema the source of truth).

## Implementation notes

- Generate the channel/command reference from the **M01-T04 typed schema** (each service
  declares its channels/payloads once) so docs can't drift.
- This is the human-facing surface of the M01-T04 schema; keep them coupled.

## Open questions

- Output format from the schema (markdown table, JSON Schema, an interactive page) — pick one;
  generation is already the chosen path.

## References

- M01-T04 (typed schema source of truth), all of M03–M09 + M10 (channels/commands),
  M00-T03 (YAML config)
