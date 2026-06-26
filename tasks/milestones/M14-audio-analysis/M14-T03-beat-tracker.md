---
id: M14-T03
title: Beat Tracker
milestone: M14
status: todo
priority: P2
estimate: S
depends_on: [M14-T01]
tags: [audio, beat, aubio, service, ipc]
---

## Objective

Publish `audio.beat` events synchronised to the detected musical tempo so UI bundles can
drive beat-reactive animations (pulsing indicators, waveform highlights) without
implementing any DSP.

## Context

Caelestia's `BeatTracker` wrapped `aubio`'s `aubio_tempo_t` on top of the audio capture
base. It emitted a `beat(bpm)` signal on every detected beat onset. See
`SERVICE_INTERFACE_MAP.md §BeatTracker`.

`aubio` (C library) provides `aubio_new_tempo(method, buf_size, hop_size, samplerate)` and
`aubio_do_tempo(tempo, input, output)`. It emits a beat on each hop where a beat is
detected.

## Acceptance criteria

- [ ] `audio.beat` channel publishes `{ bpm: number }` on each detected beat onset while
      at least one subscriber is active.
- [ ] BPM value updates progressively as aubio refines its estimate.
- [ ] The service registers/unregisters with M14-T01 as a consumer.
- [ ] Generated TypeScript types cover the channel event.

## Implementation notes

aubio setup (verify exact API with context7):
- `aubio_new_tempo("default", 1024, 512, 44100)`.
- Feed 512-sample hops from M14-T01 via `new_fvec(512)` → `aubio_do_tempo(tempo, in, out)`.
- If `fvec_get_sample(out, 0) != 0`, a beat was detected. Read BPM via
  `aubio_tempo_get_bpm(tempo)`.

Runs on the same ~60 fps timer as M14-T02, or on a dedicated hop-rate callback (512/44100 ≈
11.6 ms). The latter is more accurate; the former simpler to implement. Start with the
latter.

Linking: add `aubio` to `build.zig` pkg-config deps.

## Open questions

- Should `audio.beat` also publish the raw beat onset confidence for advanced UI use?

## References

- `SERVICE_INTERFACE_MAP.md §BeatTracker`
- M14-T01 (capture pipeline)
- aubio docs: `aubio_tempo_t`
