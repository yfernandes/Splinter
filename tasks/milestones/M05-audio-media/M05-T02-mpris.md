---
id: M05-T02
title: MPRIS media service
milestone: M05
status: done
priority: P2
estimate: M
depends_on: [M04-T01]
tags: [media, mpris, dbus, service]
---

## Objective

Track media players over MPRIS and expose now-playing metadata plus transport controls on
the bus, so a media widget can show the current track and drive playback.

## Context

- Research §4: session-bus names under `org.mpris.MediaPlayer2.*`; discover via `ListNames`
  on `org.freedesktop.DBus`, track lifecycle via `NameOwnerChanged`; metadata/state/controls
  on `org.mpris.MediaPlayer2.Player`.
- Pure D-Bus — sits on the M04-T01 helper.

## Acceptance criteria

- [x] Discover existing MPRIS players (`ListNames`, filter prefix) and react to
      `NameOwnerChanged` (appear/disappear).
- [x] Per player: read `PlaybackStatus`, `Metadata` (title, artist, album, art url, length),
      `Position`; subscribe to `PropertiesChanged`.
- [x] Channel `media.players` (array) and `media.active` (a chosen primary player).
- [x] Commands: `media.playpause`, `media.next`, `media.previous`, `media.seek`,
      `media.setActive` — routed to the right player's `Player` interface.
- [x] Players appearing/disappearing update the channels live.

## Implementation notes

- Album art is usually a URL (`mpris:artUrl`, often `file://`); pass the URL through and let
  the UI load it (custom-scheme/file access permitting) rather than shuttling bytes.
- "Active player" heuristic: most recently playing, or user-selected; start with "first
  playing, else first present" and allow `setActive`.

## Open questions

- Position updates: poll `Position` on a timer while playing (MPRIS doesn't always signal
  it) vs only on seek. Lean light poll (e.g. 1s) only when a player is active and playing.

## References

- research §4 (MPRIS), depends on M04-T01
