# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A **Wayland shell framework** — not a single shell, but the platform other people build
shells on. Think of the relationship between QuickShell (framework) and Caelestia (shell
built on it): zig-shell is the framework; end users write their own UI bundles and launch
them with `zig-shell <path-to-bundle>`.

The framework has three parts: a **Zig core** (daemon — all logic, state, subsystem I/O),
thin C helpers for GTK4/WebKitGTK and subsystem glue, and a **TypeScript SDK** (`sdk/lib/`) that shell
authors import into their UI bundles to get a typed, reactive IPC client.

The `shell/` directory in this repo is the **reference/test harness** — a minimal bundle used
to exercise the IPC and surface machinery during development. It is not "the shell".

Early-stage: a working POC plus a detailed plan in `tasks/`.

## Look up APIs — do not infer them

You have access to **context7** (CLI, MCP, and likely a skill). **USE IT.** This project
leans on fast-moving, easy-to-misremember APIs — GTK4, gtk4-layer-shell, WebKitGTK 6.0,
PipeWire, GIO/D-Bus, Wayland protocols, Zig 0.16 std, plus libs like `zig-wayland`/`ziglua`.
Do **not** infer or guess function signatures, schemas, config keys, or types from memory —
training data is stale for these. Fetch current docs via context7 (or the official source)
before writing against any library API, even ones you think you know.

## Before you start coding

- **Zig 0.16 is pre-release and its language/std/build APIs have churned** (ArrayList,
  `std.io`/readers, the build system, `for`/iterator syntax, etc.). Whatever Zig you
  remember is probably an older version. Verify against 0.16 — check existing code in this
  repo, the installed std (`zig env`), or context7 — instead of writing from recall.
- **`tasks/**/*.md` is the design authority.** A task's `## Open questions` are *deliberately*
  unresolved decisions — do not silently pick one and bake it in. Either follow the lean the
  task documents, or surface the choice. Settled decisions live in each `PLAN.md`
  "Decisions" and in "Project-wide directions" below.
- **Testing policy — test the pure core, not the glue.** Refactor safety comes from covering
  the stable, logic-dense, *pure* code: parsers (Hyprland event stream, `/proc`, SPA pods),
  the IPC envelope/schema codec, state reducers, config→struct mapping, endianness
  conversion. Aim high there (these are pure — ~near-total coverage is natural). The
  GTK/D-Bus/PipeWire/Wayland callback plumbing is **intentionally
  exempt** — the architecture keeps logic above the seam precisely so it stays unit-testable;
  don't write mock-heavy tests for glue. **No blanket coverage gate** (it would reward fake
  tests for hard-to-reach glue); if a gate is ever added, scope it to the pure dirs only.
  Prefer small, well-scoped source files over huge all-in-one modules. Soft rule: if a file
  goes past roughly 500 lines mostly because of `test` blocks, split those tests into a
  sibling `*_tests.zig` or `tests.zig` and import it from `src/test_all.zig`; use judgement,
  not line-count theater.
  Run with `zig build test`; pure modules register themselves in `src/test_all.zig` via
  `_ = @import("…")`.

## Commands

```sh
zig build          # compile + link -> zig-out/bin/zig-shell
zig build run      # build then launch the bar
```

- **There is no test suite yet** and no linter configured. Zig 0.16 is required.
- **Do not run `zig build run` for verification.** It launches a persistent
  gtk4-layer-shell surface that needs a live Wayland compositor and interactive teardown.
  Verify with `zig build` (a clean exit + the binary appearing is the signal).
- Runtime/system deps (Arch names): `gtk4 gtk4-layer-shell webkitgtk-6.0`. It must be
  **webkitgtk-6.0** (the GTK4 build) — `webkit2gtk-4.1` is GTK3 and will not work.

## Commits

Follow Conventional Commits: `type(scope): summary` (`feat`, `fix`, `docs`, `refactor`,
`chore`, …). When the work maps to a task, **use its ID as the scope** — e.g.
`refactor(M00-T01): establish source tree`; otherwise scope by area, e.g. `docs(tasks): …`.

## Build system constraints (these will bite you — they are deliberate, not accidental)

`build.zig` drives compilation through `zig cc` via `addSystemCommand`, **not**
`addExecutable`/`zig build-exe`. This is mandatory:

- `zig build-exe` hits `unhandled relocation type R_X86_64_PC64` in `crt1.o:.sframe` from
  GCC 16 (a Zig 0.16 bug); `-flld` segfaults on the same input. Only `zig cc` (clang driver
  + LLD) links correctly.
- **Never `@cImport` GTK/GLib/WebKit headers.** Their `_Pragma`-bearing macros
  (`G_GNUC_BEGIN_IGNORE_DEPRECATIONS`) crash Zig 0.16's translate-c. GTK/WebKit interaction
  stays behind clean headers in `src/shell/`; `@cImport` is fine on *clean* opaque headers
  such as `src/shell/shell.h`, `src/services/dbus/dbus.h`, and `src/services/audio/pipewire.h`.
- C sources are discovered with `find src -name '*.c' -print` and pkg deps live in one array
  in `build.zig` — add a `.c` file next to its owning module or add a system lib without
  restructuring.
- `build.zig.zon` requires a **valid `.fingerprint`** on Zig 0.16. If you add deps and the
  fingerprint is wrong, `zig build` prints the correct value — copy it, don't guess.

## Architecture (the big picture)

Four layers, top to bottom — the boundaries between them are the whole design:

```
Web UI (TS, in WebKitGTK)  --typed JSON IPC-->  Zig core/services  --narrow C ABI-->  C helpers --> GTK/GIO/PipeWire
```

1. **Shell author's UI bundle** (TypeScript, any framework): the user-provided bundle that
   zig-shell loads into the WebView. Has **zero** knowledge of GTK or any Linux subsystem.
   Talks to the core **only** through the TypeScript SDK and message-passing IPC. The `shell/`
   directory in this repo is the reference/test bundle — not "the shell".
2. **Zig core** (`src/core/`, `src/services/`): owns all logic, state, and subsystem I/O. An
   IPC broker routes events up / commands down; each service module turns one noisy
   subsystem (Hyprland, PipeWire, D-Bus, sysfs…) into clean reactive state on a channel.
3. **C helpers**: thin adapters colocated with the modules they support. `src/shell/` owns
   GTK app/window lifecycle, layer-shell config, WebKit embed, and main-loop helpers;
   subsystem C glue lives beside its service (for example D-Bus and PipeWire). **Plumbing
   only**; application logic never leaks here.
4. GTK4 + gtk4-layer-shell + WebKitGTK + GIO + PipeWire.

Load-bearing principles (violating these is almost always wrong):

- **IPC, not FFI, is the Zig↔UI boundary.** The UI bundle exchanges JSON envelopes, never
  calls a Zig function or sees a GObject. This is what lets shell authors develop their UI
  in a plain browser against mock fixtures, and lets either half be rewritten independently.
- **The IPC boundary is fully type-safe.** One schema is the source of truth (leaning: Zig
  types canonical, generate TypeScript via comptime reflection). A wrong channel/payload
  must fail to compile in the UI and be rejected at the Zig broker.
- **The TypeScript SDK is a public library.** `sdk/lib/` is distributed so shell authors can
  import it into their own bundles. Its API is a stable public surface — design changes
  there are breaking changes for downstream shell authors.
- **Adding a feature = adding a Zig service module + a channel.** If it needs C glue, keep
  that glue beside the service and expose only a narrow clean header. Service modules follow
  the shape documented in `src/services/README.md`.
- **Threading:** GTK/WebKit calls happen on the GLib main loop; service threads marshal onto
  it before publishing to the broker.

Each major directory has a `README.md` describing its role (`src/shell/`, `src/core/`,
`src/services/`, `shell/`, `protocols/`) — read those before adding files there. The
current entry point is `src/main.zig`.

## Planning & conventions live in `tasks/`

`tasks/` is the source of truth for *what to build and in what order* — a master plan
(`tasks/README.md`) plus milestones `M00`–`M11`, one markdown file per task. **Before
starting non-trivial work, read the relevant milestone `PLAN.md` and task file**; they carry
the design decisions, acceptance criteria, and open questions. When you complete a task,
keep its frontmatter `status` and the milestone `PLAN.md` checkbox in sync (the only two
places status lives). Task/milestone IDs are zero-padded two digits (`M01-T04`).

## Project-wide directions (settled; don't relitigate)

- **Framework, not a single shell.** zig-shell is the platform; shell authors supply the UI
  bundle. The `shell/` directory in this repo is the reference/test harness. Don't conflate
  "the product" with the reference bundle or design the API around our own test widgets.
- **Wayland-only, by design.** No Windows/macOS ever; no X11 now or likely ever — don't add
  X11 abstractions or fallbacks. Target wlroots-style compositors (Hyprland first).
- **Static config is YAML** (chosen for readability — not JSON/ZON). JSON is only the IPC
  wire format.
- **Extensibility uses three surfaces** (all settled in `M10`):
  - **Embedded Lua config VM** (`shell.lua`) — the daemon hosts a Lua VM via `ziglua` (system
    lua5.4). Lua is a *config language*: it returns a config table, reads broker state, subscribes
    to events, and issues commands. Zig owns all subsystem state and unsafe work.
  - **Out-of-process plugins** — any-language subprocess connects to the daemon socket; this
    is the primary mechanism for adding new capabilities. No Zig required, no core recompile.
  - **`shell-ctl`** — thin one-shot CLI client to the socket; enables Hyprland keybinds and
    pipe-to-jq workflows.
- **Libraries are welcome if good quality** — don't hand-roll what a vetted lib does (e.g.
  `zig-wayland`, a Zig YAML lib, `ziglua`). Native Zig is the default only when it's actually
  the better choice; C++ is allowed sparingly when a C++-only lib is the right tool.
