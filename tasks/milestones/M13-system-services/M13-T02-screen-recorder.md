---
id: M13-T02
title: Screen Recorder service
milestone: M13
status: todo
priority: P2
estimate: M
depends_on: [M01-T02, M08-T04]
tags: [service, ipc, process, screencopy]
---

## Objective

Let a shell bundle start, stop, and pause a screen recording via IPC commands, with the
daemon managing the capture subprocess lifecycle and publishing recording state on a typed
channel. The daemon does not implement capture in-process; it spawns and supervises an
external capture tool.

## Context

M08-T04 adds `wlr-screencopy-unstable-v1` for single-frame capture (screenshots,
thumbnails). Video recording is a different concern: frame-by-frame capture + encoding is
handled best by a purpose-built tool. The daemon's role is process supervision.

Caelestia's `Recorder.qml` exposed `start(extraArgs?)`/`stop()`/`togglePause()` — see
`SERVICE_INTERFACE_MAP.md §Recorder`. The Svelte port has a stub; the recording path is
still described as "native-owned".

Supported backends (in priority order, first found wins unless overridden in config):
1. `wf-recorder` — wlroots-native, outputs to file.
2. `ffmpeg` with a PipeWire source — works on any Wayland compositor with PipeWire screencast.

## Acceptance criteria

- [ ] `recorder.state` channel publishes `{ state: "idle" | "recording" | "paused",
      outputPath: string?, startedAt: i64? }`.
- [ ] `recorder.start({ outputPath?, extraArgs? })` spawns the backend process and
      transitions state to `recording`.
- [ ] `recorder.stop()` terminates the subprocess cleanly (SIGTERM → wait → SIGKILL if
      needed) and transitions to `idle`.
- [ ] `recorder.togglePause()` sends SIGSTOP/SIGCONT to the subprocess and reflects
      `paused`/`recording` state.
- [ ] If the subprocess exits unexpectedly, `state` returns to `idle` and an error event
      is published.
- [ ] Backend binary (wf-recorder / ffmpeg) is detected at daemon startup; the channel
      reports `{ available: false }` if neither is found.
- [ ] Generated TypeScript types cover the channel and all commands.

## Implementation notes

Use `std.process.Child` (Zig 0.16 API) to spawn and manage the subprocess.

Default output path: `~/Videos/recording-<iso8601>.mp4` (resolved via `$HOME`).

`wf-recorder` args: `wf-recorder -f <outputPath> [extraArgs...]`.  
`ffmpeg` args (PipeWire): `ffmpeg -f lavfi -i pipewire -vcodec libx264 <outputPath>`
(simplified; exact args TBD with context7 fetch at implementation time).

State machine:
```
idle --start--> recording --togglePause--> paused --togglePause--> recording
recording --stop--> idle
paused --stop--> idle
```

Config (shell.lua / YAML): `recorder.backend` (`auto | wf-recorder | ffmpeg`),
`recorder.defaultOutputDir`.

## Open questions

- Should `start` block until the first frame is confirmed, or return immediately and let
  the state channel signal `recording`?
- Do we need per-monitor capture selection for v1, or is default output sufficient?

## References

- `SERVICE_INTERFACE_MAP.md §Recorder`
- M08-T04 (screencopy protocol — single frame path)
- `src/services/README.md`
- `wf-recorder` man page / GitHub
