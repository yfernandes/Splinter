---
id: M14-T04
title: Lyrics Service
milestone: M14
status: todo
priority: P2
estimate: L
depends_on: [M05-T02]
tags: [audio, lyrics, http, service, ipc]
---

## Objective

Expose a `lyrics` channel that delivers time-synchronised lyric lines for the active MPRIS
track, with a fetch order of local `.lrc` file → LRCLIB API, and per-track backend
preference persisted across daemon restarts.

## Context

Caelestia's `Lyrics` singleton (in the C++ plugin) tracked the active MPRIS player, fetched
lyrics from up to three backends (Local, LRCLIB, NetEase), cached results to disk, let the
user select a candidate from multiple matches, and published a `lyrics` list with
`indexForTime(time)` / `timeForIndex(index)` helpers. See
`SERVICE_INTERFACE_MAP.md §Lyrics`.

NetEase is geographically restricted and has no stable public API contract — skip for v1.
LRCLIB is open, well-documented, and the de-facto standard for synced lyrics on Linux.

## Acceptance criteria

- [ ] `lyrics.state` channel publishes:
      `{ lines: string[], currentIndex: int, loading: bool, hasLyrics: bool,
         trackArtist: string, trackTitle: string, offset: int }`.
- [ ] When the active MPRIS track changes (M05-T02), the service triggers a new fetch cycle.
- [ ] Fetch order: local `.lrc` (same directory as media file, or `~/.cache/zig-shell/lyrics/`)
      → LRCLIB search → `hasLyrics: false`.
- [ ] LRCLIB results with multiple candidates are exposed as a separate
      `lyrics.candidates` event; the UI can issue `lyrics.selectCandidate({ id })` to
      choose one.
- [ ] Selected candidate (per track) and backend preference are persisted in a small
      SQLite table so the choice survives daemon restarts.
- [ ] `lyrics.setOffset({ ms: int })` adjusts `currentIndex` relative to playback position.
- [ ] `currentIndex` updates are driven by the MPRIS `position` tick, not a separate timer.
- [ ] HTTP requests use Zig's `std.http.Client` (verify API with context7 for Zig 0.16).
- [ ] Generated TypeScript types cover all channel events and commands.

## Implementation notes

LRCLIB API (public, no auth needed):
- Search: `GET https://lrclib.net/api/search?track_name=<>&artist_name=<>&album_name=<>`.
- By track: `GET https://lrclib.net/api/get?artist_name=<>&track_name=<>&album_duration=<>`.
- Response includes `syncedLyrics` (LRC format) and `plainLyrics`.

LRC parsing: lines are `[mm:ss.xx] text`. Parse into `{ timeMs: i64, text: string }[]`.
`indexForTime(ms)` is a binary search over the sorted array.

HTTP client: Zig 0.16's `std.http.Client` API has changed significantly from 0.13/0.14.
**Fetch current docs via context7 before writing any HTTP code.**

SQLite persistence: reuse the same helper as M15-T01 (app database) if that lands first, or
introduce a minimal `src/services/db/` wrapper (open file, prepare, step, finalize).

## Open questions

- Should `currentIndex` be published on every MPRIS position tick, or throttled to once per
  line change? Position ticks can be 1 Hz or faster depending on the player.
- Is local LRC lookup in the same directory as the file appropriate for a framework, or
  should the lookup path be fully config-driven?

## References

- `SERVICE_INTERFACE_MAP.md §Lyrics`
- M05-T02 (MPRIS track/position events)
- LRCLIB API docs: https://lrclib.net/docs
- Zig 0.16 `std.http.Client` (fetch via context7 — API changed in 0.14+)
