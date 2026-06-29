# M05 — Audio & Media

> Volume control and now-playing. Two independent services: PipeWire (native C API) for
> audio devices and streams, MPRIS (D-Bus) for media players.

## Goal

Expose audio sinks/sources with volume/mute control and default-device tracking, and expose
MPRIS player metadata/transport controls, on the bus.

## Scope

- **PipeWire:** node enumeration, volume/mute read+write with perceptual scaling, default
  sink/source tracking via the `default` metadata object.
- **MPRIS:** discover `org.mpris.MediaPlayer2.*` services, read metadata/playback state,
  control transport.

## Decisions

- **PipeWire via `libpipewire-0.3`** directly (research §3), bypassing WirePlumber. Runs its
  own `pw_thread_loop` — events marshalled to the broker via the M01-T02 threading rule.
- **Perceptual volume:** UI works in 0–1 perceptual; convert `visual = cbrt(linear)` on read
  and `linear = visual^3` on write (research §3).
- **Default device:** parse the `default` metadata object's JSON values
  (`default.audio.sink`/`source`), match to the node map (research §3).
- **MPRIS via the M04-T01 D-Bus helper** on the session bus.

## Exit criteria

- [ ] `audio.sinks`/`audio.sources` list devices; default is identified and tracked live.
- [ ] Setting volume/mute from the UI changes system audio and reflects back.
- [ ] `media.players` exposes current track + state; play/pause/next/prev work from the UI.

## Tasks

- [x] M05-T01 — PipeWire audio service (nodes, volume/mute, defaults)
- [x] M05-T02 — MPRIS media service
