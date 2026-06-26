---
id: M15-T03
title: Image Cache
milestone: M15
status: todo
priority: P2
estimate: M
depends_on: [M15-T02]
tags: [service, ipc, images, cache]
---

## Objective

Provide an async image scaling and cropping service so shell bundles can request a
thumbnail or scaled preview of any local image and get back a stable cache path, without
running any image processing in WebKit or JavaScript.

## Context

Caelestia's `ImageCacher`, `CachingImageProvider`, and `IUtils` provided a schedule-on-
demand pipeline that stored results keyed by `(sourcePath, size, fillMode)`. See
`SERVICE_INTERFACE_MAP.md §ImageCacher`.

The primary use case is wallpaper thumbnails: a shell bundle issues
`image.cache({ path, width, height, fillMode })` for each wallpaper, then subscribes to
`image.ready` events to know when a `file://` path is available to put in a CSS
`background-image`.

## Acceptance criteria

- [ ] `image.cache({ path: string, width: int, height: int, fillMode: "crop"|"fit"|"stretch" })`
      enqueues a scale+crop job. If the result is already cached, the `image.ready` event
      fires immediately (or synchronously as a reply).
- [ ] `image.ready({ path: string, cachePath: string, width: int, height: int })` event
      published when a job completes.
- [ ] `image.cachePathFor({ path, width, height, fillMode })` query returns the stable cache
      path if already computed, without triggering a new job.
- [ ] Cache stored at `~/.cache/zig-shell/images/<sha256_of_source>-<w>x<h>-<mode>.webp`.
- [ ] Processing runs on a worker thread pool (min 2 threads); WebKit main loop is not
      blocked.
- [ ] Cache entries are not evicted automatically in v1 (cache grows until the user clears
      it; eviction is a v2 concern).
- [ ] Generated TypeScript types cover the command and event.

## Implementation notes

Image processing: use `libvips` (C library, available via pkg-config as `vips`) for
scale+crop. It is significantly faster than ImageMagick for this use case and has a clean C
API. Alternatively `stb_image` + `stb_image_resize` (header-only, simpler to link) if
`vips` is considered too heavy a dependency. Decide at implementation time after checking
package availability on common distros.

Fill modes:
- **Crop**: scale to cover target size, then center-crop.
- **Fit**: scale to fit within target size, preserving aspect ratio (letterbox).
- **Stretch**: scale to exact target size ignoring aspect ratio.

Cache key: `SHA-256(sourcePath + ":" + width + "x" + height + ":" + fillMode)` truncated
to 32 hex chars (collision-resistant enough for a local cache).

Worker pool: `std.Thread.spawn` × N; a mutex-guarded FIFO queue; workers loop on the queue
and signal the broker (via M01-T02 thread-safe publish) when done.

## Open questions

- `libvips` vs `stb_image` + `stb_image_resize` — weight vs. simplicity. Decide at
  implementation with a quick package scan.
- Should cache hit detection use file existence (`std.fs.access`) or an in-memory hash set?
  File existence is simpler and correct after daemon restarts.

## References

- `SERVICE_INTERFACE_MAP.md §ImageCacher §CachingImageProvider §IUtils`
- M15-T02 (filesystem model — path source)
- libvips C API: https://www.libvips.org/API/current/
- stb_image: https://github.com/nothings/stb
