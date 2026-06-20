---
id: M02-T02
title: Hot reload & browser-dev workflow
milestone: M02
status: todo
priority: P1
estimate: M
depends_on: [M02-T01, M01-T05]
tags: [frontend, dx]
---

## Objective

Make UI iteration fast: edit a file under `ui/`, see it without restarting the daemon; and
make the full UI runnable in a normal browser against M01's mock mode, so most front-end work
needs no compositor at all.

## Context

- The payoff of "IPC not FFI": the UI is a static bundle + a message client, so a browser +
  fixtures is a complete dev environment.
- Two loops: (a) in-shell reload for integration, (b) browser + mock for pure UI work.

## Acceptance criteria

- [ ] In-shell reload: a dev affordance (file watch on `ui/`, or a `reload` command on the
      bus, or WebKit devtools reload) refreshes the WebView on change.
- [ ] WebKit Web Inspector is enabled in a dev/debug build for DOM/JS debugging.
- [ ] Browser-dev: a documented way to serve `ui/` over plain HTTP for a browser, with the
      M01 client falling back to mock mode (fixtures) when no core transport exists.
- [ ] A short `ui/README.md` documents both loops.

## Implementation notes

- File watch can be Zig (`inotify`) emitting a `dev.reload` event the client listens for, or
  simpler: enable WebKit's developer extras and reload manually. Pick the cheapest that
  unblocks iteration; note the choice.
- Gate devtools/inspector behind the M00-T03 config or a build flag — off in release.
- For browser-dev, any static server works (`python -m http.server`); the contract is just
  that M01-T05 detects the missing relay and loads fixtures.

## Open questions

- Auto-reload on change vs manual — auto is nicer but file-watch + WebKit reload reliability
  varies. Start manual + devtools; add inotify auto-reload if it proves worth it.

## References

- depends on M02-T01 (asset serving), M01-T05 (mock mode)
- WebKitGTK `webkit_settings_set_enable_developer_extras`
