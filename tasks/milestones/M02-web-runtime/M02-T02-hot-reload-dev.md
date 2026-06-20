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

Make shell author iteration fast: edit a file in the bundle, see it without restarting the
daemon; and make any bundle runnable in a normal browser against M01's mock mode, so most
UI work needs no compositor or daemon at all.

## Context

- The payoff of "IPC not FFI": a shell author's bundle is a static bundle + the IPC client,
  so a browser + fixtures is a complete dev environment — no compositor running.
- Two loops: (a) in-shell reload for integration testing, (b) browser + mock for pure UI
  work. Both should be first-class and documented.
- This is a framework-level concern: the dev loop is part of what makes zig-shell a good
  platform to build on.

## Acceptance criteria

- [ ] In-shell reload: a dev affordance (file watch on the bundle dir, or a `reload` command
      on the bus, or WebKit devtools reload) refreshes the WebView on change.
- [ ] WebKit Web Inspector is enabled in a dev/debug build for DOM/JS debugging.
- [ ] Browser-dev: a documented way to serve any bundle over plain HTTP, with the M01 client
      falling back to mock mode (fixtures) when no core transport exists.
- [ ] SDK documentation covers both dev loops for shell authors.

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
