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

- **In-shell:** the reference bundle is served via a custom `app://` scheme (`M02-T01`);
  reload without restarting the daemon (`M02-T02`).
- **Browser:** `ipc-client.ts` falls back to **mock mode** (loads `fixtures/`) when no
  core transport is present — shell authors can develop their UI with no compositor running.

## Type-check

```sh
cd ui && npm run typecheck   # tsc --noEmit — no build output needed
```

Type safety: channels and payloads are statically checked against types generated
from the core's schema (`M01-T04`) — a wrong channel/payload won't compile.
