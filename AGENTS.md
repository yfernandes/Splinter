# AGENTS.md

Guidance for Codex and other coding agents working in this repository.

## What This Is

This is a Wayland/Hyprland desktop shell with a web-technology UI, a Zig core, and a thin C seam to GTK4. Conceptually it is similar to QuickShell, but the UI is HTML/CSS/TypeScript instead of QML and the logic is Zig instead of C++.

The project is early-stage: a working proof of concept plus a detailed plan in `tasks/`.

## Look Up APIs

Use Context7 or official documentation before writing against library, framework, SDK, API, CLI, or cloud-service surfaces. This project depends on fast-moving APIs that are easy to misremember:

- GTK4
- gtk4-layer-shell
- WebKitGTK 6.0
- PipeWire
- GIO/D-Bus
- Wayland protocols
- Zig 0.16 standard library and build APIs
- `zig-wayland`
- `ziglua`

Do not infer function signatures, schemas, config keys, or types from memory. Zig 0.16 is pre-release and its language, stdlib, and build APIs have churned; verify against installed code, existing repository patterns, Context7, or official docs.

## Before Coding

- `tasks/**/*.md` is the design authority. Read the relevant milestone `PLAN.md` and task file before non-trivial work.
- A task's `## Open questions` are deliberately unresolved. Do not silently pick one and bake it in. Follow the task's documented lean or surface the choice.
- Settled decisions live in each `PLAN.md` "Decisions" section and in "Project-Wide Directions" below.
- Each major directory has a `README.md` describing its role. Read it before adding files there.
- Respect the existing architecture boundaries. Features belong in Zig service modules plus typed IPC channels, not in the C seam.

## Commands

```sh
zig build          # compile + link -> zig-out/bin/zig-shell
zig build run      # build then launch the bar
zig build test     # run pure Zig tests, as modules are added
```

Verification should usually use `zig build`.

Do not run `zig build run` for routine verification. It launches a persistent gtk4-layer-shell surface requiring a live Wayland compositor and interactive teardown.

Runtime/system dependencies, using Arch package names:

```sh
gtk4
gtk4-layer-shell
webkitgtk-6.0
```

It must be `webkitgtk-6.0`, the GTK4 build. `webkit2gtk-4.1` is GTK3 and will not work.

## Testing Policy

Test the pure core, not the glue.

Refactor safety should come from covering stable, logic-dense pure code:

- parsers such as Hyprland event streams, `/proc`, and SPA pods
- IPC envelope/schema codecs
- state reducers
- config-to-struct mapping
- endianness conversion

The GTK/D-Bus/PipeWire/Wayland callback plumbing is intentionally exempt from pure-unit coverage. Do not add mock-heavy tests for glue. If a coverage gate is ever added, scope it to pure modules only.

Prefer small, well-scoped source files over large all-in-one modules. As a soft rule, if a file crosses roughly 500 lines mostly because of its `test` blocks, split those tests into a sibling `*_tests.zig` or `tests.zig` file and import it from `src/test_all.zig`. Use judgement: a cohesive file is better than a mechanical split.

Pure modules register themselves in `src/test_all.zig` via `_ = @import("...")`.

## Build System Constraints

`build.zig` drives compilation through `zig cc` via `addSystemCommand`, not `addExecutable` or `zig build-exe`. This is deliberate:

- `zig build-exe` hits `unhandled relocation type R_X86_64_PC64` in `crt1.o:.sframe` from GCC 16, and `-flld` segfaults on the same input. Only `zig cc` links correctly here.
- Never `@cImport` GTK/GLib/WebKit headers. Their `_Pragma`-bearing macros crash Zig 0.16 translate-c. GTK/WebKit interaction stays behind clean headers in `src/shell/` and module-local C helpers.
- `@cImport` is fine for clean opaque headers, such as `src/shell/shell.h`, `src/services/dbus/dbus.h`, and `src/services/audio/pipewire.h`.
- C sources are discovered with `find src -name '*.c' -print` in `build.zig`, and pkg deps live in one array there. Add a `.c` file next to the module it supports without restructuring the build.
- `build.zig.zon` requires a valid `.fingerprint` on Zig 0.16. If adding deps and the fingerprint is wrong, `zig build` prints the correct value; copy it instead of guessing.

## Architecture

The four layers are:

```text
Web UI (TS, in WebKitGTK) --typed JSON IPC--> Zig core/services --narrow C ABI--> C helpers --> GTK/GIO/PipeWire
```

1. Web UI (`shell/`, TypeScript reference bundle): widgets and theming. It has zero knowledge of GTK or Linux subsystems. It talks to the core only through message-passing IPC.
2. Zig core (`src/core/`, `src/services/`): owns logic, state, and subsystem I/O. An IPC broker routes events up and commands down. Service modules turn noisy subsystems into clean reactive state on channels.
3. C helpers: thin adapters colocated with their semantic owner. `src/shell/` owns GTK app/window lifecycle, layer-shell config, and WebKit embed; service modules own subsystem glue such as GIO D-Bus and PipeWire. Plumbing only; application logic does not belong here.
4. GTK4, gtk4-layer-shell, WebKitGTK, GIO, PipeWire, and other system libraries.

Load-bearing principles:

- IPC, not FFI, is the Zig-to-UI boundary. The UI exchanges JSON envelopes, never calls Zig functions or sees GObjects.
- The IPC boundary is fully type-safe. One schema is the source of truth. The current lean is canonical Zig types with generated TypeScript via comptime reflection.
- A wrong channel or payload should fail to compile in the UI and be rejected at the Zig broker.
- Adding a feature usually means adding a Zig service module plus a channel. If it needs C glue, keep that glue beside the service and expose only a narrow clean header.
- GTK/WebKit calls happen on the GLib main loop. Service threads marshal onto it before publishing to the broker.

## Project-Wide Directions

- Wayland-only by design. Do not add Windows, macOS, X11, or X11 fallback abstractions.
- Target wlroots-style compositors, with Hyprland first.
- Static config is YAML. JSON is only the IPC wire format.
- Lua is the scripting and extension language.
- A plugin system will allow extending the core without modifying it; mechanism is deliberately left open in milestone `M10`.
- Good-quality libraries are welcome. Do not hand-roll what a vetted library already does.
- Native Zig is the default only when it is actually the better choice. C++ is allowed sparingly when a C++-only library is the right tool.

## Task System

Read `tasks/skills/agents/codex.md` before selecting, claiming, or closing
Docket tasks. Use `./task` for task lifecycle state; do not hand-edit Docket
assignment state, rendered flow sections, or issue status frontmatter.

## Tasks And Status

Planning lives in Docket under `tasks/`, with one issue scope per milestone
such as `M00-foundation` and `M14-audio-analysis`. Historical completed work
is archived under each scope's `done/` directory.

When completing a task, use `./task close <task-id>` so Docket updates issue
state, assignment state, rendered flow sections, and task-worktree commits
atomically.

Task and milestone IDs are zero-padded two digits, such as `M01-T04`.

## Commits

Use Conventional Commits:

```text
type(scope): summary
```

Examples:

```text
refactor(M00-T01): establish source tree
docs(tasks): clarify IPC schema direction
```

When work maps to a task, use its ID as the scope. Otherwise scope by area.
