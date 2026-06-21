# M04 — System State

> The first batch of "sensor" services: machine vitals and power. Also home to a
> **cross-cutting foundation** — the GIO D-Bus helper — because UPower lives on D-Bus and so
> do half the milestones after this. Land the helper here, reuse it everywhere.

## Goal

Publish CPU/memory/disk stats, screen/keyboard brightness (read + write), and battery /
power-profile state on the bus, and provide the reusable GIO D-Bus client helper that M05–M09
depend on.

## Scope

- **D-Bus helper** (GIO-based): connect to system/session bus, call methods, read/watch
  properties, subscribe to signals, track object managers — wrapped so service modules don't
  each reimplement GVariant marshalling. Integrates with the GLib main loop GTK already runs.
- **System stats:** `/proc/stat` (CPU%), `/proc/meminfo` (mem), `statvfs` (disk) — polled.
- **Brightness:** `/sys/class/backlight/*` and `/sys/class/leds/*` read/write.
- **Power:** UPower (battery state) + power-profiles-daemon (profiles), event-driven via
  `PropertiesChanged`.

## Decisions

- **D-Bus via GIO** (`gio-2.0`), not raw `libdbus`, since GLib/GTK is already linked and the
  main loop is shared (research §4 recommendation). GVariant is the marshalling currency.
- **sysstat is polled** (default 1–2s, configurable); UPower/profiles are **event-driven**
  (no polling) per research §4.
- **Brightness writes** may need udev rules / `video` group; the module reads always, writes
  best-effort and surfaces a clear error if denied (research §3).

## Exit criteria

- [ ] D-Bus helper can do a sync method call, a property read, a signal subscription, and an
      ObjectManager walk — with one small Zig API.
- [ ] `system.cpu`, `system.memory`, `system.disk` channels update on the poll interval.
- [ ] `power.battery` and `power.profile` reflect real state and react to changes live.
- [ ] `brightness.screen` reads; a command sets it (or reports a permission error cleanly).

## Tasks

- [x] M04-T01 — GIO D-Bus client helper (shared foundation)
- [x] M04-T02 — System stats (procfs/statvfs) service
- [x] M04-T03 — Brightness (sysfs) service
- [ ] M04-T04 — Power: UPower battery + power-profiles
