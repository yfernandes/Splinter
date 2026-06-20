---
id: M06-T01
title: NetworkManager service (wifi + ethernet)
milestone: M06
status: todo
priority: P1
estimate: L
depends_on: [M04-T01]
tags: [network, dbus, service]
---

## Objective

Expose network devices, WiFi access points, and connection state, with commands to scan and
connect/disconnect — published on the bus.

## Context

- Research §2 aux: `org.freedesktop.NetworkManager` at `/org/freedesktop/NetworkManager`;
  `GetAllDevices`, `DeviceAdded/Removed`; per-device `DeviceType` (1 ethernet, 2 wifi).
  Wireless: `GetAllAccessPoints`, `AccessPointAdded/Removed`; AP props `Ssid` (ay),
  `Strength` (y 0–100), `Mode`, `Flags`/`WpaFlags`/`RsnFlags`.

## Acceptance criteria

- [ ] Enumerate devices; classify ethernet vs wifi; track add/remove.
- [ ] Per wifi device: list APs with `{ ssid, strength, security, bssid, active }`; decode
      `Ssid` bytes to UTF-8; derive security from the flag triplet.
- [ ] Channels: `network.devices`, `network.wifi.aps`, `network.state` (connectivity).
- [ ] Commands: `network.scan` (`RequestScan`), `network.connect` (known →
      `ActivateConnection`; new → `AddAndActivateConnection` with the `a{sa{sv}}` settings
      map), `network.disconnect` (device `Disconnect`).
- [ ] Live updates on AP/strength/activation changes.

## Implementation notes

- The new-connection settings map (`a{sa{sv}}`) is the fiddliest GVariant in the project —
  build a focused helper for the common WPA-PSK case; expand later.
- Secrets/auth (PSK entry) may trigger a PolicyKit/secret-agent flow; for v1, support
  passing the PSK in the connect command and document that enterprise/8021x is out of scope.
- Decode `Ssid` `ay` as bytes → UTF-8 (may contain non-printable; handle gracefully).
- **Library Evaluation Note:** No standalone network/WiFi libraries are required. NetworkManager is controlled via the `org.freedesktop.NetworkManager` D-Bus API, which will be consumed using the shared D-Bus helper ([M04-T01](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M04-system-state/M04-T01-dbus-helper.md)). Direct C linking to GNOME's `libnm` was evaluated but rejected due to high GObject complexity, making D-Bus the cleaner path.

## Open questions

- Registering as a NM secret agent for seamless saved-network reconnect — defer; rely on
  existing system connections + explicit PSK for new ones in v1.

## References

- research §2 aux (NetworkManager), depends on M04-T01
