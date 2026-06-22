---
id: M10-T03
title: Lua config & extension recipes
milestone: M10
status: done
priority: P2
estimate: M
depends_on: [M00-T03, M10-T01, M10-T02]
tags: [lua, config, docs, extensibility]
---

## Objective

Document how Lua relates to YAML static config and provide copy-pasteable recipes for the
common config, coordination, CLI, and plugin extension patterns.

## Context

- M00-T03 made **YAML** the static, declarative config and deferred dynamic/programmatic
  config to Lua. M10-T01 gives that Lua config a daemon-hosted VM with a curated API.
- Lua is the config-as-code layer: variables, helper functions, conditionals, and small
  coordination hooks. It is not the mechanism for adding new subsystem services.
- Out-of-process plugins (M10-T02) handle extension cases that need their own process,
  language runtime, dependencies, or long-lived service state.

## Acceptance criteria

- [x] Docs explain the YAML↔Lua relationship, keeping YAML as the simple declarative default
      and Lua as the dynamic config-as-code path.
- [x] Docs show that Lua config produces the same validated `Config` struct as the YAML loader
      (M00-T03), with errors reported with script context.
- [x] If supported by M10-T01, docs show `shell.lua` importing YAML fragments for declarative
      sections, using the daemon YAML loader rather than a Lua-side parser.
- [x] A "recipes" doc: react to an event, add a custom widget data source, expose a command,
      ship a small plugin — each as a copy-pasteable example.
- [x] Examples work against the typed bus and (where relevant) M01 mock fixtures.

## Implementation notes

- Don't let Lua config undermine YAML's readability win — YAML stays the recommended path for
  simple setups; Lua is the escape hatch for dynamic needs.
- The mix-and-match story should stay boring: Lua may load YAML fragments into tables, then
  return one final config. Avoid docs that imply two independent config systems.
- Recipes should distinguish three roles clearly:
  - Lua config runs in the daemon's curated config VM.
  - Subprocess plugins are separate programs that speak IPC and own external capabilities.
  - `shell-ctl` is a one-shot command-line IPC client.
- This is partly documentation — coordinate with the M11 docs milestone so recipes live with
  the rest of the reference.

## Open questions

- Whether to document YAML fragments inside Lua or mutually exclusive entry points. Lean:
  document fragment composition if M10-T01 keeps it simple; otherwise document either
  `config.yaml` or `shell.lua`.

## References

- M00-T03 (YAML config + the deferred question), M10-T01 (Lua config VM), M10-T02 (plugins),
  M10-T04 (`shell-ctl`), M11 (docs)
