# `ui/` — the web front-end

The shell's UI, authored in HTML/CSS/**TypeScript**, rendered inside WebKitGTK.
It has zero knowledge of GTK or any Linux subsystem — it talks to the Zig core
**only** through the typed IPC client over message passing.

| Path         | Role | Milestone |
| ------------ | ---- | --------- |
| `index.html` | entry document for the bar surface | M02-T01 |
| `lib/`       | generated IPC types + the TypeScript client | M01-T04/T05 |
| `widgets/`   | reusable widgets (clock, workspaces, audio…) | M02-T03 |
| `themes/`    | design-token themes (CSS custom properties)  | M02-T03 / M11-T02 |
| `fixtures/`  | recorded bus envelopes for mock-mode dev     | M01-T05 |

## Dev loops

- **In-shell:** served to the WebView via a custom `app://` scheme (`M02-T01`);
  reload without restarting the daemon (`M02-T02`).
- **Browser:** the IPC client falls back to **mock mode** (loads `fixtures/`) when
  no core transport is present, so most UI work needs no compositor.

Type safety: channels and payloads are statically checked against types generated
from the core's schema (`M01-T04`) — a wrong channel/payload won't compile.
