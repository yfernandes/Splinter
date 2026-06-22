---
id: M00-T03
title: YAML config discovery & parsing
milestone: M00
status: done
priority: P1
estimate: M
depends_on: [M00-T02]
tags: [config, core]
---

## Objective

Load a user **YAML** config at startup into a typed Zig struct, with sane defaults when
absent. This is where users declare which monitors get bars, which UI entry point to load,
log level, and (later) per-service options. **YAML is the chosen format — explicitly not
JSON or ZON — for readability.**

## Context

- The shell is a long-running daemon; config is read once at boot (hot-reload is a later
  nicety, not now).
- Config must locate the **UI bundle** (the `shell/` directory or a path) so M02's asset server
  knows what to serve.
- This is *static, declarative* config only. **Dynamic/programmatic config and scripting are
  Lua's job (M10)** — keep this layer simple and data-only; don't grow it toward a DSL.

## Acceptance criteria

- [ ] Config path resolves `$XDG_CONFIG_HOME/zig-shell/config.yaml`, falling back to
      `$HOME/.config/zig-shell/config.yaml`.
- [ ] Parsed from YAML via a vetted Zig YAML library (we are not allergic to libs — pick a
      good one; record the choice).
- [ ] Missing config → documented defaults, daemon still boots.
- [ ] Parsed into a typed struct (e.g. `Config{ ui_path, log_level, bar: {...} }`).
- [ ] Malformed YAML fails loudly with a useful message and line context, not a panic.
- [ ] Defaults and schema documented (a `config.example.yaml` in repo root).

## Implementation notes

- **Format decision is made: YAML**, for readability. Do not reintroduce JSON/ZON for config
  (JSON remains the *IPC wire* format in M01 — different concern, different layer).
- Pick a Zig YAML parser; evaluate quality before committing (e.g. maintenance, spec
  coverage, error reporting). If none is good enough, that's a finding to surface, not a
  reason to silently fall back to ZON.
- Keep the struct small for now; service modules will extend it as they land. Use a nested
  struct per future service so M03+ can add fields without churn.
- Resolve `ui_path` to an absolute path at load time so M02 doesn't re-resolve.

## Open questions

- Which Zig YAML library — confirm a well-maintained one with good error messages, or
  vendor/wrap a C YAML lib (`libyaml`) via `cImport` if the Zig options are weak.
  * **Research Findings:** Evaluated candidates:
    * **`ymlz`** (by `pwbh`): Best candidate for configuration parsing as it supports compile-time reflection to parse YAML straight into Zig structs.
    * **`yaml.zig`** (by `inge4pres`): Strict YAML 1.2.2 spec compliance, heavily tested.
    * **`zig-yaml`** (by `kubkon`): Available on Context7 (`/kubkon/zig-yaml`) but still in active development.
  * **Verdict:** Prefer `ymlz` for reflection-based struct deserialization. Fall back to C `libyaml` via `@cImport` if native spec support proves insufficient.
- How YAML static config and Lua programmatic config (M10) coexist is now framed in M10:
  YAML remains the simple declarative default, while `shell.lua` is the dynamic config-as-code
  path that emits the same validated `Config`. M10 leans toward allowing `shell.lua` to import
  YAML fragments through this same YAML loader, but should fall back to either-or config if
  fragment composition creates parser duplication or lifecycle complexity.

## References

- master README §2 (Tech choices: YAML), §3 (conventions), M02 (depends on `ui_path`), M10 (Lua)
