# zig-shell SDK

TypeScript library for building shell UIs on top of zig-shell. Shell authors import these
files into their own bundle; the daemon distributes the SDK alongside itself.

> **Note:** This guide will move to `docs/sdk.md` as the project matures (M11-T02).

```
sdk/
  lib/ipc-client.ts   — IpcClient, Store, and the store() helper
  lib/ipc-types.ts    — generated channel/payload types (do not edit by hand)
  fixtures/index.ts   — recorded payloads for mock-mode dev (browser dev loop)
```

## Quick start

```ts
import { IpcClient, store } from './sdk/lib/ipc-client.js';

const ipc = IpcClient.create();   // auto-detects live vs mock
await ipc.ready;

const ws = store(ipc, 'hyprland.workspaces');
ws.on((data) => {
  console.log('active workspace:', data.name);
});
```

No framework required. `IpcClient` is a plain class with no dependencies; mount it in any
framework (Svelte, Solid, React, web components, vanilla JS) or none at all.

## IpcClient

### `IpcClient.create(opts?)`

Returns a live or mock client.

- **Live** (inside WebKitGTK): auto-detected via `window.webkit.messageHandlers.core`.
  Sends real JSON envelopes to the zig-shell broker.
- **Mock** (browser, no daemon): auto-detected when the WebKit transport is absent, or
  forced with `{ mock: true }`. Delivers payloads from `fixtures/index.ts` instead.

```ts
const ipc = IpcClient.create();         // auto-detect
const ipc = IpcClient.create({ mock: true }); // force mock
```

### `ipc.ready`

`Promise<void>` — resolves when the transport is ready to use. Always resolves immediately
in mock mode. Await it before subscribing to avoid missed events.

```ts
await ipc.ready;
```

### `ipc.isMock`

`boolean` — true when running in mock mode (browser dev loop).

### `ipc.subscribe(channel, callback)`

Subscribe to events on a typed channel. Returns an unsubscribe function.

```ts
// exact channel
const unsub = ipc.subscribe('hyprland.workspaces', (ws) => {
  // ws: { id: number; name: string; monitor: string; active: boolean }
  console.log(ws.name);
});

// prefix wildcard — receives all events whose channel starts with "hyprland."
const unsub = ipc.subscribe('hyprland.*', (payload) => {
  console.log(payload); // typed as the union of all hyprland.* payloads
});

// clean up
unsub();
```

TypeScript enforces that the channel name and callback payload type match the generated
schema (`ipc-types.ts`). A typo in the channel name or a wrong payload shape is a
compile-time error.

### `ipc.command(channel, args)`

Send a typed command and await the reply. Rejects on error or after a 5 s timeout.

```ts
const result = await ipc.command('hyprland.focus', { target: '2' });
// result: { focused: boolean }
```

Commands are not dispatched in mock mode — the promise rejects immediately with a
descriptive error. Add a mock handler in the fixture file if you need to test command
flows in the browser.

## Store helper

`Store<T>` wraps a single channel subscription, holding the last-seen value and notifying
listeners on each update. Use it to bridge the IPC stream into any reactive system.

### `store(ipc, channel)`

Convenience factory — equivalent to `new Store(ipc, channel)`.

```ts
import { store } from './sdk/lib/ipc-client.js';

const audioStore = store(ipc, 'audio.sink.default');

// Subscribe to future values; fires immediately if a value is already cached.
const unsub = audioStore.on((sink) => {
  console.log(`volume: ${sink.volume}%, muted: ${sink.muted}`);
});

// Read the current value synchronously (undefined before first event).
const current = audioStore.get();

// Dispose: unsubscribes from IPC and clears all listeners.
audioStore.dispose();
```

**Using Store with a reactive framework:**

Svelte:
```ts
// workspaces.ts
export const workspaces = store(ipc, 'hyprland.workspaces');
```
```svelte
<script>
  import { workspaces } from './workspaces.ts';
  let ws;
  workspaces.on(v => ws = v);
</script>
{#if ws}<span>{ws.name}</span>{/if}
```

Solid:
```ts
const [ws, setWs] = createSignal<EventPayloads['hyprland.workspaces']>();
store(ipc, 'hyprland.workspaces').on(setWs);
```

## Mock mode / fixtures

`fixtures/index.ts` holds static payloads for every channel, typed against the generated
schema so they can't drift from the real wire format.

```ts
// sdk/fixtures/index.ts
import type { EventPayloads } from '../lib/ipc-types.js';

export const fixtures: Partial<EventPayloads> = {
  'hyprland.workspaces': { id: 1, name: '1', monitor: 'DP-1', active: true },
  'audio.sink.default':  { volume: 50, muted: false },
};
```

When a subscriber calls `subscribe(channel, cb)` in mock mode, the client looks up the
fixture for that channel and queues the payload as a microtask — matching the async
behaviour of the live broker.

### Adding a fixture for a new channel

1. Add the channel definition in `src/core/ipc/schema.zig` and regenerate types:
   `zig build ipc-types`
2. Add a representative payload to `sdk/fixtures/index.ts`. TypeScript will error if the
   shape doesn't match.

## Dev loops

### Loop A — In-shell (compositor required)

```sh
zig build run -Ddev=true
```

Starts the daemon with WebKit devtools enabled and a file-watcher that reloads the WebView
on any change inside the bundle directory (`shell/` by default). Right-click → Inspect
Element for the JS console.

In a second terminal, watch-compile the bundle:
```sh
cd shell && npm run watch
```

Edit TS → esbuild rebuilds `dist/main.js` → watcher reloads WebKit automatically.

### Loop B — Browser (no compositor needed)

```sh
cd shell && npm run dev   # esbuild serve on :8080
# open http://localhost:8080 in any browser
```

`IpcClient` auto-detects the absence of the WebKit transport and switches to mock mode,
delivering payloads from `fixtures/index.ts`. No daemon, no Wayland compositor — ideal
for iterating on layout, styles, and widget logic.

## Type-check

```sh
cd sdk && npm run typecheck    # SDK itself
cd shell && npm run typecheck  # reference bundle (includes SDK types)
```
