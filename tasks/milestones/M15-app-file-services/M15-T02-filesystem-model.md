---
id: M15-T02
title: Filesystem Model
milestone: M15
status: todo
priority: P1
estimate: M
depends_on: [M01-T02]
tags: [service, ipc, filesystem, inotify]
---

## Objective

Expose a `fs` channel that lets a shell bundle request a recursive directory listing with
optional filtering (images only, dirs only) and receive live change notifications when a
watched path changes — primarily for wallpaper pickers and media browsers.

## Context

Caelestia's `FileSystemModel` and `FileSystemEntry` (C++ plugin) provided async recursive
indexing, inotify-based live updates, and MIME type detection. See
`SERVICE_INTERFACE_MAP.md §FileSystemModel`.

The motivating use case is the wallpaper picker: a shell bundle lists `~/Wallpapers/**`,
watches for additions/removals, and displays thumbnails via M15-T03. But the service is
general enough for any file-browsing UI.

## Acceptance criteria

- [ ] `fs.list({ path: string, recursive?: bool, filter?: "all" | "images" | "dirs" })`
      command returns a reply with `FileEntry[]`:
      `{ path: string, name: string, isDir: bool, isImage: bool, size: int,
         relativePath: string, mimeType: string? }`.
- [ ] MIME detection is lazy: run only for entries where `isImage` is ambiguous (extension
      not in a known image suffix list); fill `mimeType` async and push an update event.
- [ ] `fs.watch({ path: string })` sets up an inotify watch on the directory (and
      subdirectories if recursive). `fs.unwatch({ path: string })` removes it.
- [ ] `fs.changed` event pushed when any watched directory sees an add, remove, or rename;
      includes the affected path.
- [ ] Changes debounced at 200 ms to avoid flooding on bulk copies.
- [ ] Recursive scan runs on a worker thread; partial results are pushed as they arrive
      (or a final snapshot — see open questions).
- [ ] Unit tests: path sorting, filter logic, MIME heuristic for common image extensions.
- [ ] Generated TypeScript types cover all commands and events.

## Implementation notes

Use `std.fs.Dir.iterate()` for the initial scan. For inotify: `inotify_init1(IN_CLOEXEC)`,
`inotify_add_watch(fd, path, IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO)`. Read
events on a dedicated thread; marshal to the broker via the threading pattern from M01-T02.

Image extension heuristic: `.jpg .jpeg .png .gif .webp .avif .bmp .tiff .svg`. Anything
outside this list that claims to be an image needs MIME detection via `magic.h` or
`/etc/mime.types` lookup (keep it simple for v1 — just the extension list is fine).

`relativePath` is computed relative to the root path passed in `fs.list`.

## Open questions

- Should `fs.list` stream partial results (entries pushed as they're discovered) or wait
  for the full scan and push once? Streaming is nicer for large directories but more
  complex.
- Should inotify watches recurse into subdirectories automatically, or require the caller
  to issue separate `fs.watch` calls per subdirectory?

## References

- `SERVICE_INTERFACE_MAP.md §FileSystemModel §FileSystemEntry`
- M15-T03 (image cache — consumes `FileEntry.path`)
- `src/services/README.md`
- Linux inotify(7) man page
