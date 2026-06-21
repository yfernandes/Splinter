---
id: M10-T03
title: Lua programmatic config & extension recipes
milestone: M10
status: todo
priority: P2
estimate: M
depends_on: [M00-T03, M10-T01]
tags: [lua, config, docs, extensibility]
---

## Objective

Resolve how Lua relates to the YAML static config, optionally letting users express config
programmatically in Lua, and document the common extension recipes so the scripting/plugin
surface is approachable.

## Context

- M00-T03 made **YAML** the static, declarative config and explicitly deferred dynamic/
  programmatic config to Lua. This task closes that open question.
- Lua here means `zig-shell-lua` (M10-T01) — an external process, not an embedded runtime.
  Programmatic config, if supported, is "run a Lua script that returns a table the config
  loader validates" — the same external-client model.
- The user framed Lua as a "config/scripting language" — so beyond scripting (M10-T01), some
  users will want awesome/wezterm-style programmatic config.

## Acceptance criteria

- [ ] A decision + docs on the YAML↔Lua config relationship: e.g. YAML is the base,
      Lua may compute/override values; or Lua config is an alternative entry that emits the
      same typed config struct. Pick one, document it, keep YAML the simple default.
- [ ] If adopted: a Lua config entry point that produces the same validated `Config` struct as
      the YAML loader (M00-T03), with errors reported with script context.
- [ ] A "recipes" doc: react to an event, add a custom widget data source, expose a command,
      ship a small plugin — each as a copy-pasteable example.
- [ ] Examples work against the typed bus and (where relevant) M01 mock fixtures.

## Implementation notes

- Don't let Lua config undermine YAML's readability win — YAML stays the recommended path for
  simple setups; Lua is the escape hatch for dynamic needs.
- Reuse the M10-T01 `zig-shell-lua` client; config-in-Lua is mostly "run a script that
  returns a table the loader validates" — the same out-of-process model.
- This is partly documentation — coordinate with the M11 docs milestone so recipes live with
  the rest of the reference.

## Open questions

- Whether to ship Lua config at all in v1, or keep Lua strictly for scripting/plugins and
  leave config as YAML-only until there's demand. Lean: scripting first, programmatic config
  only if requested.

## References

- M00-T03 (YAML config + the deferred question), M10-T01 (Lua runtime), M11 (docs)
