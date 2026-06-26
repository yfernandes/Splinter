---
id: M14-T02
title: CAVA Frequency Bars
milestone: M14
status: todo
priority: P1
estimate: M
depends_on: [M14-T01]
tags: [audio, visualiser, cava, service, ipc]
---

## Objective

Publish a `audio.bars` channel event at display-rate cadence containing a normalised float
array of frequency bar values, enabling UI bundles to render a spectrum visualiser without
any audio or FFT code on the JS side.

## Context

Caelestia's `CavaProvider` wrapped `libcava` on top of the `AudioProvider`/`AudioProcessor`
base pair, processing PCM chunks from `AudioCollector` and publishing updated bar values.
See `SERVICE_INTERFACE_MAP.md §CavaProvider`.

`libcava` is the library factored out of the `cava` terminal visualiser project. It handles
windowing, FFT, frequency mapping, and bar smoothing internally; the caller just feeds PCM
and reads bar values.

## Acceptance criteria

- [ ] `audio.bars` channel publishes `{ values: number[], settled: bool }` at approximately
      60 fps while at least one subscriber is active.
- [ ] `settled` is `true` once all bars have reached their target height (useful for entry
      animations).
- [ ] Bar count is configurable via config (default: 20); range 4–256.
- [ ] Values are normalised 0–1 (0 = silence, 1 = peak).
- [ ] The service registers/unregisters with M14-T01 as a consumer; the capture pipeline
      shuts down if no other consumers remain.
- [ ] Generated TypeScript types cover the channel.

## Implementation notes

libcava C API (verify with context7 at implementation time):
- `cava_init(config)` → `cava_plan` / `cava_execute(plan, input_l, input_r, bars_left,
  bars_right)` loop. Feed mono input to both channels.
- Output is `cava_plan->bars_left[i]` (or right), normalised by `cava_plan->height`.

Processing runs on a timer (16 ms / ~60 fps) on a dedicated GLib timeout or a Zig thread.
Pull the latest chunk from M14-T01, feed to libcava, map results to `f32[barCount]`,
broadcast on the channel.

`settled` detection: all bars within epsilon of target for N consecutive frames (N ~10).

Linking: add `libcava` to `build.zig` pkg-config deps (`cava`). If `cava` is not installed,
the bar service reports `{ available: false }`.

## Open questions

- Should bar count changes at runtime be supported (re-init libcava), or require daemon
  restart?

## References

- `SERVICE_INTERFACE_MAP.md §CavaProvider`
- M14-T01 (capture pipeline)
- libcava GitHub / pkg-config name `cava`
- `src/services/README.md`
