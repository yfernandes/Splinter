# `ui/` — reference bundle & IPC SDK

This directory serves two distinct purposes:

1. **`lib/` — the TypeScript IPC SDK** (`ipc-types.ts`, `ipc-client.ts`). This is a
   **distributable library** that shell authors import into their own UI bundles to get a
   typed, reactive client for the zig-shell IPC bus. It is the public API surface of the
   framework — treat changes here as breaking changes for downstream shell authors.

2. **Everything else** (`index.html`, `widgets/`, `themes/`, `fixtures/`) — the **reference
   / test harness**. A minimal bundle used to develop and exercise the framework. It is
   *not* "the shell"; end users supply their own bundle via `zig-shell <path-to-bundle>`.

Shell authors: import `lib/ipc-client.ts` (and the generated `lib/ipc-types.ts`) into your
own project. The reference bundle here is a working example you can fork or ignore entirely.

| Path         | Role | Milestone |
| ------------ | ---- | --------- |
| `lib/ipc-types.ts`  | **SDK** — generated IPC types (source of truth → schema codegen) | M01-T04 |
| `lib/ipc-client.ts` | **SDK** — typed IPC client library for shell authors | M01-T05 |
| `index.html` | reference harness — entry document | M02-T01 |
| `widgets/`   | reference harness — example widgets (clock, workspaces, audio…) | M02-T03 |
| `themes/`    | reference harness — design-token themes (CSS custom properties)  | M02-T03 / M11-T02 |
| `fixtures/`  | SDK dev aid — recorded bus envelopes for mock-mode development | M01-T05 |

## Dev loops

Two first-class workflows — choose the one that fits your task.

### Loop A — In-shell (integration, compositor required)

Run with dev mode enabled:

```sh
zig build run -Ddev=true
```

What this does:
- Enables the **WebKit Web Inspector** (right-click → Inspect Element for DOM / JS debugging).
- Starts an **inotify file-watcher** on the bundle directory. Any file change triggers an
  automatic WebView reload (~300 ms debounce). Edit your TS/CSS/HTML, save, and the bar
  updates without restarting the daemon.

You can also activate dev mode on a production build at runtime:
```sh
ZIG_SHELL_DEV=1 ./zig-out/bin/zig-shell
```
(This skips the `-DZIG_SHELL_DEV` devtools flag but still starts the watcher. Build with
`-Ddev=true` to also get the inspector context menu.)

### Loop B — Browser (pure UI, no compositor needed)

`ipc-client.ts` auto-detects the absence of the WebKit transport and switches to **mock
mode**, loading fixture data from `fixtures/index.ts`.

Serve any bundle over HTTP:

```sh
cd ui && npm run dev          # python3 -m http.server 8080
# then open http://localhost:8080 in any browser
```

Or from any bundle directory:
```sh
python3 -m http.server 8080
```

In the browser the IPC client uses `fixtures/` payloads for all channels. No daemon, no
compositor. Ideal for iterating on layout, styles, and widget logic in isolation.

## Type-check

```sh
cd ui && npm run typecheck   # tsc --noEmit — no build output needed
```

Type safety: channels and payloads are statically checked against types generated
from the core's schema (`M01-T04`) — a wrong channel/payload won't compile.
