---
id: M05-T01
title: PipeWire audio service (nodes, volume/mute, defaults)
milestone: M05
status: done
priority: P1
estimate: L
depends_on: [M01-T02]
tags: [audio, pipewire, service]
---

## Objective

A PipeWire client that enumerates audio nodes, reads/writes volume and mute with perceptual
scaling, and tracks the default sink/source — published on the bus with commands to change
them.

## Context

- Research §3: link `libpipewire-0.3`; hook `pw_registry` for `PW_TYPE_INTERFACE_Node`; read
  `media.class` (`Audio/Sink`, `Audio/Source`, `Stream/Output/Audio`); volume/mute live in
  `SPA_PARAM_Props` SPA pods (`channelVolumes`, `channelMap`, `mute`).
- This is the most involved native-C integration (SPA pod building/parsing). The C-heavy SPA
  code lives beside the audio service in `src/services/audio/`; Zig drives it and owns state.

## Acceptance criteria

- [ ] Init `pw_thread_loop` + context + core + registry; clean shutdown.
- [ ] Enumerate nodes; classify by `media.class`; track id↔node map with names/descriptions.
- [ ] Parse `SPA_PARAM_Props` for `channelVolumes`, `channelMap`, `mute`.
- [ ] Perceptual scaling: publish `cbrt(linear)`; on set, write `visual^3` via
      `pw_node_set_param` building an `SPA_TYPE_OBJECT_Props` pod.
- [ ] Default sink/source: read the `default` metadata object, parse JSON values, match node;
      command to set default writes `{"name": ...}` via `pw_metadata_set_property`.
- [ ] Channels: `audio.sinks`, `audio.sources`, `audio.default` (+ optionally per-app
      `audio.streams`). Commands: `audio.setVolume`, `audio.setMute`, `audio.setDefault`.
- [ ] All PipeWire callbacks marshalled off the `pw_thread_loop` to the main loop before
      `publish` (M01 rule).

## Implementation notes

- SPA pod build/parse is the sharp edge — wrap it in a small, well-tested C helper exposing
  plain accessors (`get_volume`, `set_volume`, `get_mute`) so Zig never touches `spa_pod`.
- See research §3 for the init sketch and the cube-root rationale.
- Per-app stream volume (`Stream/Output/Audio`) is a nice-to-have; gate behind a flag if it
  complicates v1.
- **Library Evaluation Note:** Native Zig PipeWire wrappers like **`zig-pipewire-stream`** (by `evaleek`) only support audio stream playback/capture. Direct C API integration linking `libpipewire-0.3` via `@cImport` remains the only viable path to query nodes and parse complex SPA Pod configurations.

## Open questions

- Multi-channel volume: collapse to a single scalar (max/avg) for the UI, or expose the
  array? Start scalar (max of `channelVolumes`), keep the array available.

## References

- research §3 (PipeWire), M01-T02
