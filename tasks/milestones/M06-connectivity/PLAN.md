# M06 — Connectivity

> Network and Bluetooth. Both are D-Bus ObjectManager-style services on the M04-T01 helper,
> so this milestone is mostly modelling and command surfaces, not new transport work.

## Goal

Expose WiFi/Ethernet state and access points with connect/disconnect/scan, and Bluetooth
adapters/devices with pair/connect/disconnect, on the bus.

## Scope

- **NetworkManager** (system bus): devices, wireless APs, activation.
- **BlueZ** (system bus): ObjectManager-tracked adapters/devices, battery, control methods.

## Decisions

- **NetworkManager via D-Bus** (`org.freedesktop.NetworkManager`); device discovery via
  `GetAllDevices` + `DeviceAdded/Removed`; APs via `GetAllAccessPoints` +
  `AccessPointAdded/Removed` (research §2 aux).
- **BlueZ via the ObjectManager pattern** (`org.bluez`, root `/`, `InterfacesAdded/Removed`)
  — adapters `org.bluez.Adapter1`, devices `org.bluez.Device1` + `Battery1` (research §1 aux).
- **No custom agents:** delegate Bluetooth pairing auth to the system agent (matches
  QuickShell — research §1 aux). PolicyKit/secret prompts for NM are likewise out of scope
  here.

## Exit criteria

- [ ] WiFi AP list with SSID/strength/security; scan, connect to known + new, disconnect.
- [ ] Ethernet presence/state reflected.
- [ ] Bluetooth adapter power/discovery toggle; device list with connected/paired/battery;
      connect/disconnect/pair.

## Tasks

- [ ] M06-T01 — NetworkManager service (wifi + ethernet)
- [ ] M06-T02 — BlueZ Bluetooth service
