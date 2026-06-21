---
id: M03-T01
title: Socket connection, hydration & event parser
milestone: M03
status: done
priority: P0
estimate: M
depends_on: [M01-T02]
tags: [hyprland, ipc, service]
---

## Objective

Connect to Hyprland's request and event sockets, hydrate initial state from JSON queries,
and parse the event stream into typed events. This is the I/O floor of the module and the
first instance of the service-module pattern.

## Context

- Research §1: two Unix sockets under `$XDG_RUNTIME_DIR/hypr/<sig>/` (fallback `/tmp/...`):
  `.socket.sock` (request/reply, one shot per command) and `.socket2.sock` (persistent
  event stream, `\n`-terminated lines of `name>>>data`).
- Zig std has everything: `std.net` for Unix sockets, `std.json` for `j/` responses.

## Acceptance criteria

- [x] Resolve socket dir from `HYPRLAND_INSTANCE_SIGNATURE` + `$XDG_RUNTIME_DIR`, fallback
      `/tmp/hypr/<sig>/`; clear error if the signature is unset (not running under Hyprland).
- [x] Persistent connection to `.socket2.sock`, read line-by-line, robust to partial reads.
- [x] Each line split on `>>>` into `(event, data)`; data tokenised with the "last field
      keeps commas" rule.
- [x] One-shot request helper on `.socket.sock`: write command, read to EOF, close.
- [x] `j/monitors`, `j/workspaces`, `j/clients` parsed into typed structs at startup.
- [x] Reconnect logic if the event socket drops (Hyprland restart) without crashing.
- [x] Read loop runs off the main thread; events handed to M03-T02 via the M01 threading rule.

## Implementation notes

- Sketch (from research):
  ```zig
  const sig = std.posix.getenv("HYPRLAND_INSTANCE_SIGNATURE") orelse return error.NotHyprland;
  // build "<runtime>/hypr/<sig>/.socket2.sock", connect, readUntilDelimiterOrEof('\n')
  // split on ">>>", then parse comma args up to N-1
  ```
- Keep parsing pure (slices in → typed events out) so it's unit-testable on captured stream
  samples — record a few real `socket2` dumps as fixtures.
- The request socket is short-lived per call; don't hold it open.

## Open questions

- Which events to handle in v1 vs ignore: start with `workspace`, `focusedmon`,
  `activewindow`, `openwindow`/`closewindow`, `createworkspace`/`destroyworkspace`,
  `monitoradded`/`monitorremoved`. Expand later.

## References

- research §1 (Hyprland IPC), M01-T02 (broker/threading), feeds M03-T02
