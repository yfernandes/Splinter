---
id: M04-T03
title: Brightness (sysfs) service
milestone: M04
status: done
priority: P2
estimate: S
depends_on: [M01-T02]
tags: [brightness, sysfs, service]
---

## Objective

Read and set screen (and keyboard) backlight via sysfs, published as a normalised 0–1 value
on the bus with a command to change it.

## Context

- Research §3: `/sys/class/backlight/<dev>/{brightness,max_brightness}` for screen,
  `/sys/class/leds/<dev>/` for keyboard. Writes need root or a udev rule mapping
  `brightness` write to the `video` group.

## Acceptance criteria

- [x] Enumerate backlight devices under `/sys/class/backlight/`; pick/configure one.
- [x] Read `brightness`/`max_brightness`; publish `brightness.screen` as `{ value: 0..1,
      raw, max, device }`.
- [x] Command `brightness.set { value: 0..1 }` writes `round(value*max)` to `brightness`.
- [x] Write permission failure → clear `error` reply naming the udev-rule remedy, no crash.
- [x] React to external changes (poll lightly or watch the file) so the UI stays in sync.
- [x] Keyboard backlight (`/sys/class/leds/*::kbd_backlight`) supported if present.

## Implementation notes

- Writing to sysfs is plain file IO (research §3 `setBrightness` sketch). Reads always work;
  writes are best-effort.
- External brightness changes (hotkeys) won't emit an event — use a light poll or an inotify
  watch on the `brightness` file to keep the published value fresh.

## Open questions

- Cubic/perceptual curve for the slider? Audio uses cube-root (M05); brightness is usually
  linear-ish but a perceptual option is nice. Default linear; revisit.

## References

- research §3 (sysfs brightness), M01-T02
