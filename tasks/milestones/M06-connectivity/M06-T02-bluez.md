---
id: M06-T02
title: BlueZ Bluetooth service
milestone: M06
status: done
priority: P2
estimate: M
depends_on: [M04-T01]
tags: [bluetooth, dbus, service]
---

## Objective

Expose Bluetooth adapters and devices with their state and battery, plus
power/discovery/connect/pair controls, on the bus.

## Context

- Research §1 aux: `org.bluez` via ObjectManager at `/`; watch `InterfacesAdded/Removed`.
  Adapter `org.bluez.Adapter1` (`Powered`, `Discovering`, `Discoverable`, methods
  `StartDiscovery`/`StopDiscovery`/`RemoveDevice`). Device `org.bluez.Device1`
  (`Address`, `Alias`, `Connected`, `Paired`, `Icon`, …) + optional `org.bluez.Battery1`
  (`Percentage` → /100). No custom pairing agent — delegate to the system agent.

## Acceptance criteria

- [x] ObjectManager walk to seed adapters/devices; track via `InterfacesAdded/Removed`.
- [x] Adapter channel `bt.adapters { alias, powered, discovering, discoverable }`.
- [x] Device channel `bt.devices { address, alias, icon, connected, paired, battery? }`.
- [x] Commands: `bt.setPowered`, `bt.scan` (start/stop discovery), `bt.connect`,
      `bt.disconnect`, `bt.pair`, `bt.remove`.
- [x] Battery percentage normalised to 0..1 when `Battery1` is present.
- [x] Live updates on connect/pair/battery changes.

## Implementation notes

- This is the cleanest ObjectManager consumer — it doubles as the reference for the M04-T01
  ObjectManager helpers.
- Pairing prompts (PIN/passkey) are handled by the system agent; we just call `Pair()` and
  reflect the resulting `Paired`/`Connected` state.
- **Library Evaluation Note:** No standalone Bluetooth libraries are required. Linux Bluetooth is controlled via the `org.bluez` D-Bus API, which will be consumed using the shared D-Bus helper ([M04-T01](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M04-system-state/M04-T01-dbus-helper.md)). Standard low-level HCI C APIs (`bluetooth/bluetooth.h`, etc.) were evaluated but rejected as too complex, confirming D-Bus calls as the industry-standard way to manage devices.

## Open questions

- Surface multiple adapters or assume one? Model as a list but UI may default to the first.

## References

- research §1 aux (BlueZ), depends on M04-T01
