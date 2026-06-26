---
id: M15-T01
title: App Database
milestone: M15
status: todo
priority: P1
estimate: L
depends_on: [M01-T02]
tags: [service, ipc, launcher, sqlite, xdg]
---

## Objective

Parse all installed `.desktop` files, build a sorted application list with launch frequency
tracking, and expose it on the `apps` channel so shell bundles can implement a launcher
without any file or SQLite access in TypeScript.

## Context

Caelestia's `AppDb` QML singleton was backed by SQLite and fed by Quickshell's desktop
entry objects. In zig-shell the daemon owns both the parsing and the database. See
`SERVICE_INTERFACE_MAP.md §Application Database`.

The sort order is: favourite-pattern matches first → launch frequency descending → locale-
aware name ascending — identical to Caelestia. Favourite patterns come from config (glob
or regex wildcards anchored as `^name$`).

## Acceptance criteria

- [ ] `apps.list` channel publishes `AppEntry[]`:
      `{ id: string, name: string, comment: string?, exec: string, icon: string?,
         genericName: string?, categories: string[], keywords: string[], frequency: int }`.
- [ ] Sort order: favourites → frequency desc → name asc (locale-aware).
- [ ] `apps.launch({ id: string })` increments the frequency counter in SQLite and execs the
      entry (via `g_spawn_async` or `std.process.Child` detached).
- [ ] inotify watch on each `$XDG_DATA_DIRS/applications/` directory; on change, re-scan
      and re-publish `apps.list` (debounced, ~500 ms).
- [ ] Favourite patterns are read from config and converted to anchored regexes at startup.
- [ ] SQLite DB stored at `~/.local/share/zig-shell/app-frequency.sqlite`; created
      automatically.
- [ ] Unit tests: `.desktop` parser (required keys, `Exec` field unescaping, `NoDisplay`
      filtering), sort comparator.
- [ ] Generated TypeScript types cover the channel and `launch` command.

## Implementation notes

`.desktop` parsing: the INI-like format is straightforward — section headers `[Group]`,
key=value lines, localised values `Name[fr]=`. Required: `Name`, `Exec`, `Type=Application`.
Skip entries where `NoDisplay=true` or `Hidden=true`.

`Exec` field processing: strip field codes (`%f`, `%u`, `%F`, `%U`, etc.), unescape
`\\` → `\`, `\n` → newline, handle quoted arguments.

XDG search paths: `$XDG_DATA_HOME/applications` + each dir in `$XDG_DATA_DIRS` +
`/usr/share/applications` fallback.

SQLite: use `libsqlite3` via `@cImport` on a clean wrapper header (no GObject macros).
Schema: `CREATE TABLE IF NOT EXISTS frequency (id TEXT PRIMARY KEY, count INTEGER DEFAULT 0)`.

Icon resolution: store the icon name string; let the UI resolve it (don't ship icon lookup
in the daemon for v1).

## Open questions

- Should `apps.search({ query: string })` be a separate command with fuzzy matching
  server-side, or is client-side filtering of the published list sufficient for v1?
- How do we handle `.desktop` files with `TryExec` when the binary doesn't exist?

## References

- `SERVICE_INTERFACE_MAP.md §Application Database`
- XDG Desktop Entry Specification: https://specifications.freedesktop.org/desktop-entry-spec/
- `src/services/README.md`
- M14-T04 (SQLite wrapper precedent, if landed first)
