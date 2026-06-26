---
id: M14-T01
title: Audio Capture Pipeline
milestone: M14
status: todo
priority: P1
estimate: M
depends_on: [M05-T01]
tags: [audio, pipewire, service]
---

## Objective

Create a shared PCM capture pipeline that M14-T02 (CAVA) and M14-T03 (beat tracker) both
consume without duplicating PipeWire setup. The pipeline opens one capture node, records
512-sample S16LE mono chunks at 44100 Hz, and makes them available to consumers via a
lock-free double-buffered ring.

## Context

M05-T01 manages PipeWire *sink/source nodes* for volume/mute/routing. This task opens a
separate `PW_STREAM_FLAG_AUTOCONNECT` capture stream — an audio *input* that the user
typically won't see in a mixer — solely for analysis. These concerns are orthogonal and
should not be merged.

Caelestia's `AudioCollector` ran on a background thread, published 512-sample chunks, and
provided a `readChunk(out, count)` that multiple consumers could call without blocking
each other. See `SERVICE_INTERFACE_MAP.md §Resource Telemetry Services §AudioCollector`.

## Acceptance criteria

- [ ] A PipeWire capture stream is opened with 44100 Hz, S16LE, 1 channel, 512-sample
      quantum when the first consumer registers.
- [ ] The stream is closed when the last consumer unregisters (ref-counted).
- [ ] `readChunk(buf: []i16) usize` returns the latest available chunk without blocking
      the caller; safe to call from multiple threads concurrently.
- [ ] Chunk loss (slow consumer) is silent — a consumer gets the newest available chunk,
      not a backlog.
- [ ] Unit tests: ring buffer read/write ordering under simulated concurrent access.

## Implementation notes

PipeWire capture stream setup:
- `pw_stream_new(core, "zig-shell-capture", props)` with `media.type=Audio`,
  `media.category=Capture`, `media.role=Music`.
- `pw_stream_connect(stream, PW_DIRECTION_INPUT, PW_ID_ANY, PW_STREAM_FLAG_AUTOCONNECT |
  PW_STREAM_FLAG_MAP_BUFFERS, ...)` with a pod format: `audio/raw`, `format S16`, `rate 44100`,
  `channels 1`, `samples 512`.
- On `process` callback: dequeue buffer, memcpy to the double-buffer write slot, advance
  write index atomically, enqueue buffer back.

Double buffer: two `[512]i16` slots, one `std.atomic.Value(u1)` write-slot index. Writer
flips the index after copying; readers atomically load the current read slot. No mutex on
the hot path.

The capture thread runs on the M05-T01 `pw_thread_loop` (reuse it; add a second stream, not
a second loop).

## Open questions

- Should sample rate and quantum be configurable in shell.lua, or are 44100/512 fixed
  constants for v1?

## References

- `SERVICE_INTERFACE_MAP.md §AudioCollector`
- M05-T01 (PipeWire thread loop setup)
- `src/services/audio/` — existing PipeWire C glue
- PipeWire docs: stream capture example
