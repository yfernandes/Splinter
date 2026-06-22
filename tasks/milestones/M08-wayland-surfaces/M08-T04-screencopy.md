---
id: M08-T04
title: Screencopy (wlr-screencopy-unstable-v1)
milestone: M08
status: todo
priority: P2
estimate: M
depends_on: [M08-T01]
tags: [wayland, screencopy, service]
---

## Objective

Capture output contents via `wlr-screencopy-unstable-v1`, enabling screenshots and (later)
thumbnails/previews surfaced to the UI.

## Context

- Research §2: `zwlr_screencopy_manager_v1_capture_output(manager, cursors, wl_output)`;
  on `buffer_done` allocate a `wl_shm` buffer of the advertised format/size; `copy(frame,
  buffer)`; consume on `ready`.

## Acceptance criteria

- [ ] Bind the manager; `capture_output` per target output.
- [ ] Allocate a `wl_shm` buffer matching the format/size from `buffer`/`buffer_done`.
- [ ] `copy` and read pixels on `ready`; handle `failed`.
- [ ] Command `screen.capture { output }` → returns/persists an image (PNG to a path, or
      base64 to the bus for small previews).
- [ ] Cursor inclusion toggle.

## Implementation notes

- `wl_shm` buffer management (mmap'd pool) is the real work — keep it beside the Wayland
  service alongside the generated protocol, expose pixels to Zig for encoding.
- Encoding to PNG can be Zig-side (or stb/libpng) — prefer writing a file for full captures
  and base64 only for small thumbnails to keep the bus light.
- This is the lowest-priority M08 item; gate behind demand.

## Open questions

- DMABUF vs SHM path: SHM is simpler and portable; DMABUF is faster but more complex. Start
  SHM.

## References

- research §2 (screencopy sequence), M08-T01
