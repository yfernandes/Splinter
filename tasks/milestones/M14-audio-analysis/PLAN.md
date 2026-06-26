# M14 — Audio Analysis

> Turn raw PipeWire PCM into visualiser data: frequency bars, beat detection, and
> synchronised lyrics. Separate from M05's routing/control surface — these are analysis
> consumers of the audio stream, not control paths.

## Goal

Add three analysis services on top of the M05 PipeWire infrastructure: a CAVA-backed
frequency bar array (for spectrum visualisers), an aubio-backed beat tracker (for
beat-reactive animations), and a lyrics service (local LRC files + LRCLIB fallback).

## Context

`SERVICE_INTERFACE_MAP.md §Resource Telemetry Services` describes the `AudioCollector`
(PipeWire capture thread), `CavaProvider` (libcava FFT), `BeatTracker` (aubio), and
`Lyrics` (LRCLIB/NetEase/local) C++ classes from the Caelestia plugin. These are the
design targets.

M05 controls PipeWire audio routing. This milestone *consumes* the PCM stream that M05
manages but does not touch volumes or default devices — the concerns are orthogonal.

## Decisions

- **Audio capture** runs in a dedicated PipeWire capture node (stream with `PW_DIRECTION_INPUT`,
  `PW_MEDIA_TYPE_AUDIO`, 44100 Hz, S16LE, 512-sample chunks). Double-buffered ring: one
  buffer per provider reads without blocking the capture thread.
- **CAVA**: use `libcava` (the library split from the cava terminal visualiser project).
  Bar count configurable; values published as `f32[]` normalised 0–1.
- **Beat Tracker**: use `aubio` tempo detection (`aubio_tempo_t`) on the captured PCM. Emits
  a `{ bpm: f32 }` event on each detected beat.
- **Lyrics**: fetch order — local `.lrc` file alongside the media file → LRCLIB API → skip.
  NetEase was in the original but is geographically restricted and undocumented; skip for v1.
  Per-track backend preference persisted in a small SQLite table.

## Exit criteria

- [ ] `audio.bars` channel publishes `{ values: f32[], settled: bool }` at ~60 fps when
      at least one subscriber is active; stops when there are none.
- [ ] `audio.beat` channel publishes `{ bpm: f32 }` events synchronised to the audio beat.
- [ ] `lyrics.state` channel publishes `{ lines: string[], currentIndex: int, loading: bool,
      hasLyrics: bool }` keyed to the active MPRIS track.
- [ ] All three channels appear in the generated TypeScript types.
- [ ] Services are ref-counted: the capture thread only runs while at least one of bars/beat
      has an active subscriber.

## Tasks

- [ ] M14-T01 — Audio Capture Pipeline (PipeWire capture node + ring buffer)
- [ ] M14-T02 — CAVA Frequency Bars
- [ ] M14-T03 — Beat Tracker (aubio)
- [ ] M14-T04 — Lyrics Service (LRCLIB + local LRC)
