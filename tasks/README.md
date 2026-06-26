# zig-shell — Task Master

> A **Wayland shell framework** — not a single shell, but the platform other people build
> shells on. The relationship to end-user shells is the same as QuickShell to Caelestia:
> zig-shell is the framework; shell authors write their own UI bundles and run them with
> `zig-shell <path-to-bundle>`. The declarative layer is HTML/CSS/TypeScript (instead of
> QML), and the logic layer is Zig (instead of C++).

This folder is the single source of truth for **what we are building and in what order**.
The code is the *what is*; this folder is the *what next*.

---

## 1. Vision

QuickShell proved that a compositor shell is really an aggregation problem: read a dozen
Linux subsystems (Hyprland IPC, PipeWire, D-Bus, sysfs, Wayland protocols), normalise them
into reactive state, and paint that state onto layer-shell surfaces. QuickShell paints with
QML. zig-shell paints with a **WebView** — and crucially, it's a **framework** that others
paint with too.

The product is the **Zig daemon + TypeScript SDK**: a typed, reactive IPC bus that turns raw
Linux subsystem noise into clean channel events, and a client library shell authors drop
into their own UI bundles. The reference bundle in `shell/` is a minimal harness for developing
and testing the framework — not the shell itself.

The bet: web tech is the most productive, most hireable, most theme-able UI stack in
existence. If we expose clean, reactive desktop state over a typed message bus, any shell
author can build a bar, overlay, or lock screen in plain HTML/CSS/TypeScript with hot
reload, devtools, and their component library of choice — without touching Zig or GTK.

**Hard non-goals (not "for now" — by design):**

- **Windows and macOS.** Out of the question. This is a Linux/Wayland project.
- **X11.** No support now, and very likely never. We don't carry X11 abstractions or
  fallbacks anywhere; the design assumes Wayland primitives directly.

**Scoped non-goals (could change later):** non-wlroots compositors. We target wlroots-style
compositors (Hyprland first) on Wayland and lean on wlroots protocols freely.

**Extensibility is a first-class goal:** the shell must be configurable and extendable
*without modifying the core* — via Lua config-as-code, subprocess plugins, and a CLI. See
`M10`.

---

## 2. Architecture

```
 shell-ctl (CLI)                         Subprocess plugins
 one-shot commands                       any language (Go, Python…)
 (thin IPC client)                       add channels / services
        │                                         │
        └─────────────────────────────────────────┘
                              │  IPC socket  (same typed envelope protocol)
                              │  subscribe / command / event / reply
┌─────────────────────────────┴────────────────────────────────┐
│  SHELL AUTHOR'S UI BUNDLE  (HTML / CSS / TypeScript)           │
│  • user-supplied; loaded via  zig-shell <path-to-bundle>       │
│  • declarative widgets, reactive state, theming                │
│  • zero direct knowledge of GTK or of any Linux subsystem      │
│  • talks to the core ONLY through the IPC SDK (sdk/lib/)       │
│  (shell/ in this repo = reference/test harness)                │
└───────────────────────────┬──────────────────────────────────┘
                            │  IPC  (typed JSON message envelopes)
                            │  subscribe / command / event / reply
                            │  payload types generated → TS + Zig
┌───────────────────────────┴──────────────────────────────────┐
│  ZIG CORE  (the daemon — all logic lives here)                 │
│  • IPC broker: routes events↑ and commands↓, manages subs     │
│  • typed channel/command schema = single source of truth      │
│  • Lua config VM: shell.lua → validated config + safe hooks   │
│  • state store: normalised, reactive, single source of truth   │
│  • service modules, each owning one subsystem:                 │
│      hyprland · pipewire · upower · networkmanager · bluez ·   │
│      notifications · tray(SNI) · mpris · idle · sessionlock ·  │
│      brightness · sysstat · polkit · greetd                    │
│  • output manager: one surface set per monitor                 │
│  • IPC socket open to external clients: UI, CLI, plugins       │
└───────────────────────────┬──────────────────────────────────┘
                            │  narrow C ABI
┌───────────────────────────┴──────────────────────────────────┐
│  C HELPERS  (colocated plumbing; barely changes)               │
│  • GTK4 app + window lifecycle                                 │
│  • gtk4-layer-shell surface config                            │
│  • WebKitWebView embed + message-handler relay                │
│  • subsystem glue for GObject / PipeWire / Wayland APIs        │
└───────────────────────────┬──────────────────────────────────┘
                            ▼
                  GTK4 · gtk4-layer-shell · WebKitGTK · GIO · PipeWire
```

### Load-bearing decisions

1. **IPC, not FFI, is the Zig↔JS boundary.** A shell author's UI bundle never calls a Zig
   function and never sees a GObject. It exchanges JSON message envelopes via the TypeScript
   SDK. This keeps each UI bundle a swappable, independently-developable artifact, and lets
   shell authors develop in a plain browser against mock fixtures with no daemon running.
   See `M01`.

2. **The IPC boundary is fully type-safe.** There is one source of truth for every channel
   and command — what messages exist and the type of each payload. From it we generate
   **TypeScript** types (UI side) and validate/serialise in **Zig** (core side), so a
   message that doesn't typecheck can't be sent from either end. The UI is authored in
   TypeScript. See `M01-T04`.

3. **The C helpers stay thin — but C/C++ and `cImport` are tools, not taboos.** `src/shell/`
   stays a minimal GObject adapter (GTK init, layer-shell, WebKit embed, message relay)
   because Zig 0.16 translate-c chokes on GTK's `_Pragma` macros — that's a *technical*
   constraint, not a stylistic one. Elsewhere: prefer native Zig, but `@cImport` is fine on
   translate-c-clean headers, good third-party libraries are welcome (see Tech choices), and
   C++ is permitted *sparingly* where a C++-only library is the right tool.

4. **Zig owns all state and all subsystem I/O.** Every service module turns a noisy Linux
   subsystem into clean reactive state and publishes it on a channel. Adding a feature =
   adding a service module + a channel; C glue, when needed, lives beside that module.

5. **One core, many surfaces.** A single daemon drives every monitor's bar/overlay/lock
   surface. The output manager maps `GdkMonitor`s to surface sets.

6. **Extendable without forking — with clear roles.** There are three extension surfaces:
   Lua config, subprocess plugins, and the CLI.
   - **Lua config-as-code** — `shell.lua` runs in a daemon-hosted Lua VM with a curated API.
     It can compute config, read selected state, subscribe to selected events, and issue
     commands through the broker. It does not reach Zig internals or implement subsystem
     services.
   - **Subprocess plugins** — any-language processes that connect to the daemon socket, add
     channels/commands, and lifecycle independently. This is the primary plugin mechanism.
   - **CLI** (`shell-ctl`) — a thin one-shot IPC client; `shell-ctl dispatch workspace 3`
     is just a command on the bus, not a special path.
   Plugins and CLI use the same typed envelope protocol the UI uses. Lua is intentionally
   narrower: config-as-code and coordination hooks, not a plugin runtime (`M10`).

### Tech choices

| Concern              | Choice                          | Notes |
| -------------------- | ------------------------------- | ----- |
| Core language        | Zig 0.16                        | prefer native Zig; `@cImport` ok on clean headers |
| UI                   | HTML/CSS/**TypeScript**         | typed IPC client, no GObject |
| IPC wire format      | JSON envelopes, **typed**       | schema is the source of truth → TS + Zig codegen |
| Static config        | **YAML**                        | chosen for readability (not JSON/ZON) |
| Scripting / dynamic  | **Lua** config VM               | `shell.lua` config-as-code with a curated daemon API (`M10`) |
| Extension model      | **out-of-process plugins**      | any-language subprocess connects to IPC socket; mechanism settled (`M10`) |
| CLI client           | **`shell-ctl`**                 | thin IPC client; falls out of the documented socket (`M10`) |
| Windowing            | GTK4 + gtk4-layer-shell         | via the thin C shim |
| UI renderer          | WebKitGTK 6.0                   | the GTK4 build (not webkit2gtk-4.1) |
| Wayland protocols    | wayland-scanner / a Zig lib     | evaluate `zig-wayland` quality (`M08`) |

**On dependencies:** we are not allergic to libraries. If a good-quality library exists, use
it (Lua bindings, a YAML parser, `zig-wayland`, etc.) instead of hand-rolling. Vet quality
first; record the choice in the relevant task. Native Zig is the default *only* when it's the
better option, not on principle.

---

## 3. Conventions & Standards

These are defaults unless stated otherwise. Consistency is the point — tooling and humans
both rely on it — but use judgement where the guidance is about code shape rather than task
metadata.

### 3.0 Code shape

- Prefer small, well-scoped files over huge all-in-one modules.
- Soft test-splitting rule: if a source file crosses roughly 500 lines mostly because of its
  tests, move those tests into a sibling `*_tests.zig` or `tests.zig` file and register it in
  `src/test_all.zig`.
- This is readability guidance, not a hard gate. Keep cohesive code together when splitting
  would make navigation worse.

### 3.1 Directory layout

```
Tasks/
  README.md                     ← this file (the master)
  _TEMPLATE.md                  ← copy this to create a new task
  milestones/
    M<nn>-<slug>/
      PLAN.md                   ← the milestone plan (goal, scope, exit criteria, task list)
      M<nn>-T<nn>-<slug>.md     ← one file per task
```

### 3.2 Identifiers

- **Milestone id:** `M<nn>` — **always two digits**, zero-padded, e.g. `M00`, `M07`, `M10`.
  Directory: `M<nn>-<kebab-slug>`. (Two digits so the filesystem sorts `M00…M11` correctly
  instead of `M0, M1, M10, M2…`.)
- **Task id:** `M<nn>-T<nn>` — both parts two digits, e.g. `M01-T03`.
  File: `M<nn>-T<nn>-<kebab-slug>.md`.
- Ids are immutable once created. If a task is dropped, mark it `cancelled`; do not reuse the id.

### 3.3 Task file frontmatter (required)

```yaml
---
id: M01-T03
title: JS IPC client library
milestone: M01
status: todo            # todo | in-progress | blocked | review | done | cancelled
priority: P1            # P0 (must) | P1 (should) | P2 (nice)
estimate: M             # S (<1d) | M (1–3d) | L (3–5d) | XL (>1wk, should be split)
depends_on: [M01-T01, M01-T02]
tags: [ipc, frontend]
---
```

### 3.4 Task body sections (in this order)

1. `## Objective` — one paragraph: what done looks like and why it matters.
2. `## Context` — links into the codebase / research / related tasks.
3. `## Acceptance criteria` — a checklist. This is the contract. Each item is verifiable.
4. `## Implementation notes` — approach, APIs, gotchas, code sketches.
5. `## Open questions` — unresolved decisions (fine to have during the sketch phase).
6. `## References` — files, docs, QuickShell source pointers.

### 3.5 Status lifecycle

`todo → in-progress → review → done`, with `blocked` as a side state (note the blocker in
the body) and `cancelled` as terminal. Keep the frontmatter `status` and the milestone
`PLAN.md` checkbox in sync — they are the only two places status lives.

### 3.6 Dependencies

`depends_on` lists task ids that must reach `done` (or at least `review`) first. Cross-
milestone dependencies are allowed and expected. The roadmap below is the coarse ordering;
`depends_on` is the fine ordering.

---

## 4. Roadmap

Milestones are roughly sequential but overlap. `M00`→`M01`→`M02` form the spine; everything
after `M03` is a service module that plugs into the established bus and can be built in
parallel.

| #   | Milestone           | Goal                                                          | Depends on |
| --- | ------------------- | ------------------------------------------------------------ | ---------- |
| M00 | Foundation          | Flip POC to the real seam; build system, YAML config, logging | —          |
| M01 | IPC Bridge          | Typed Zig↔TS message bus: protocol, transport, schema codegen | M00        |
| M02 | Web Runtime         | Asset serving, hot reload, widget conventions, multi-output   | M01        |
| M03 | Hyprland            | socket1/socket2, workspaces, clients, monitors, dispatch      | M01        |
| M04 | System State        | CPU/mem/disk (procfs), brightness (sysfs), battery/profiles   | M01        |
| M05 | Audio & Media       | PipeWire volume/mute/default, MPRIS                           | M01        |
| M06 | Connectivity        | NetworkManager (wifi/ethernet), BlueZ (bluetooth)            | M01        |
| M07 | Desktop Integration | Notifications daemon, system tray (SNI + DBusMenu)           | M01        |
| M08 | Wayland Surfaces    | session-lock, idle-notify, foreign-toplevel, screencopy      | M02        |
| M09 | Auth & Session      | polkit agent, greetd, PAM helper                             | M01        |
| M10 | Extensibility       | Lua config VM + out-of-process plugins + `shell-ctl` CLI       | M01…M07    |
| M11 | Packaging & DX      | Config schema, theming, distribution, docs, examples         | M02…M10    |
| M13 | System Services     | Idle inhibitor, screen recorder, VPN status, GameMode        | M03, M08   |
| M14 | Audio Analysis      | PipeWire capture pipeline, CAVA bars, beat tracker, lyrics   | M05        |
| M15 | App & File Services | App database (XDG + SQLite), filesystem model, image cache   | M01        |
| M16 | Reference Plugin    | Plugin SDK docs + VPN manager (canonical plugin example)     | M10        |

A **walking skeleton** (the smallest end-to-end slice worth demoing) is:
`M00` + `M01` + the workspaces slice of `M03` + a single bar widget in `M02`. Get there first;
it validates every architectural assumption at once.

---

## 5. Using this folder

- **Starting work?** Open the milestone `PLAN.md`, pick a `todo` task whose `depends_on` is
  satisfied, set it `in-progress`, and tick the box in `PLAN.md`.
- **New task?** `cp _TEMPLATE.md milestones/M<nn>-<slug>/M<nn>-T<nn>-<slug>.md`, fill the
  frontmatter, add a checkbox row to that milestone's `PLAN.md`.
- **Decisions** that outlive a task (e.g. "the IPC envelope schema") get promoted from a
  task's `## Open questions` into the relevant `PLAN.md` "Decisions" section once settled.

> This is a sketch. Estimates are guesses, some questions are open on purpose, and the
> ordering will shift once the walking skeleton teaches us something. That's expected —
> keep the *structure* rigid and let the *content* evolve.
