# M15 — App & File Services

> Launcher infrastructure: an application database backed by XDG desktop entries and SQLite,
> a recursive filesystem model with live inotify watch for wallpaper browsing, and an async
> image cache for thumbnails and wallpaper previews.

## Goal

Give shell bundles the data layer they need to build a launcher (app search, launch
frequency, categories) and a wallpaper picker (recursive directory index, live updates,
thumbnail cache) without reimplementing any of this in TypeScript or shipping a shell-
specific binary.

## Context

`SERVICE_INTERFACE_MAP.md §Application Database` and `§Image And File Models` describe the
`AppDb`, `FileSystemModel`, `FileSystemEntry`, `ImageCacher`, and `IUtils` C++ classes from
the Caelestia plugin. This milestone ports those into the Zig daemon as typed IPC channels.

The `AppDb` in Caelestia was a QML-exposed singleton backed by SQLite, fed by Quickshell's
`DesktopEntry` QML objects. In zig-shell the daemon owns the XDG `.desktop` parsing and
SQLite access — the UI side sees only the typed events.

## Decisions

- **App database** parses `$XDG_DATA_DIRS/applications/*.desktop` directly (no GIO
  dependency for this); change detection via inotify on the `applications/` directories.
- **Filesystem model** uses `std.fs` recursion + inotify for live updates. Filtering
  (images only, dirs only, etc.) happens in the daemon — the UI gets a pre-filtered list.
- **Image cache** stores scale+crop results in `~/.cache/zig-shell/images/<hash>.webp`.
  Processing runs on a worker thread. The UI requests a URL, the daemon returns a
  `file://` path when ready (or triggers a channel event).
- **Favourite app patterns** from config are anchored regexes (same semantics as
  Caelestia); sort order: favourites first → launch frequency desc → locale-aware name asc.

## Exit criteria

- [ ] `apps.list` channel publishes sorted `AppEntry[]` with `{ id, name, comment, exec,
      icon, categories, keywords, frequency }`.
- [ ] `apps.launch({ id })` increments frequency and execs the application.
- [ ] `fs.list({ path, recursive?, filter? })` channel publishes `FileEntry[]` with `{ path,
      name, isDir, isImage, size }`.
- [ ] `fs.watch({ path })` / `fs.unwatch({ path })` manage live update subscriptions; the
      `fs.changed` event is pushed when the watched directory changes.
- [ ] `image.cache({ path, width, height, fillMode })` command triggers async scale+crop;
      `image.ready({ path, cachePath })` event is published when the result is available.
- [ ] All channels appear in the generated TypeScript types.

## Tasks

- [ ] M15-T01 — App Database (XDG .desktop + SQLite frequency)
- [ ] M15-T02 — Filesystem Model (recursive index + inotify watch)
- [ ] M15-T03 — Image Cache (async scale + crop)
