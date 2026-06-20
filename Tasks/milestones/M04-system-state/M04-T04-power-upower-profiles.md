---
id: M04-T04
title: Power — UPower battery + power-profiles
milestone: M04
status: todo
priority: P1
estimate: M
depends_on: [M04-T01]
tags: [power, dbus, service]
---

## Objective

Publish battery/AC state from UPower and the active power profile from
power-profiles-daemon, fully event-driven, with a command to switch profiles.

## Context

- Research §4: UPower (`org.freedesktop.UPower`) and PowerProfiles
  (`org.freedesktop.PowerProfiles`), both on the **system** bus, both driven by
  `PropertiesChanged` (no polling).
- First consumer of the M04-T01 D-Bus helper — also validates it.

## Acceptance criteria

- [ ] UPower: `OnBattery` on `/org/freedesktop/UPower`; `GetDisplayDevice()` for the
      aggregate battery; subscribe to its `PropertiesChanged`.
- [ ] Map device props: `State` (1 charging…4 full), `Percentage` (→0..1), `EnergyRate` (W),
      `TimeToEmpty`/`TimeToFull` (s), `Type`.
- [ ] Channel `power.battery { present, state, percent, timeTo, rateW, onBattery }`.
- [ ] PowerProfiles: read `ActiveProfile`/`Profiles`; channel `power.profile`.
- [ ] Command `power.profile.set { profile }` writes `ActiveProfile`.
- [ ] No polling — values update only on `PropertiesChanged`.
- [ ] Graceful absence: if UPower or PPD isn't present, publish a `null`/absent state, don't
      crash.

## Implementation notes

- Enumerate additional devices (`EnumerateDevices`, `DeviceAdded`/`Removed`) only if we want
  per-peripheral batteries; the display device covers the common laptop case for v1.
- All values arrive on the main loop via the GIO helper → publish directly (M01 rule).

## Open questions

- Show per-device batteries (mouse/keyboard/headset) in v1? Defer; display device first.

## References

- research §4 (UPower/PowerProfiles), depends on M04-T01
