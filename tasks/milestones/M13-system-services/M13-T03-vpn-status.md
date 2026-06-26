---
id: M13-T03
title: VPN Status service
milestone: M13
status: cancelled
priority: P2
estimate: M
depends_on: [M06-T01]
tags: [service, ipc, vpn, network]
---

> **Cancelled.** VPN management requires no daemon-level access (all paths go through
> CLI process spawning), making it a better fit as an out-of-process plugin than a core
> service. Moved to M16-T02 where it serves as the primary reference plugin.

## Objective

Expose a typed `vpn` channel that reflects current VPN connection state and allows
connect/disconnect from the UI, supporting the VPN providers most common on Linux desktops:
Tailscale, WireGuard (via `wg show`), and NetworkManager-managed VPN connections.

## Context

M06-T01 covers NetworkManager wifi/ethernet and BlueZ. VPN is a distinct concern: providers
have different status surfaces, some bypass NetworkManager entirely (Tailscale, WireGuard
kernel module), and the state objects differ enough to deserve a separate service.

Caelestia's `VPN.qml` had a configuration-driven provider selection with five parsers
(Tailscale, NetBird, WARP, WireGuard, and a generic NM path) — see
`SERVICE_INTERFACE_MAP.md §VPN`. We implement the three most common: Tailscale, WireGuard,
and NM VPN, selectable via config.

## Acceptance criteria

- [ ] `vpn.state` channel publishes `{ connected: bool, provider: string, ip: string?,
      authUrl: string? }`.
- [ ] Status is polled on a configurable interval (default 10 s) by spawning the
      appropriate CLI; result is normalised to the typed state struct.
- [ ] `vpn.connect` and `vpn.disconnect` commands issue the provider-appropriate action
      and trigger an immediate status refresh.
- [ ] `vpn.toggle` flips connect ↔ disconnect.
- [ ] Provider is selected via config (`vpn.provider: auto | tailscale | wireguard | nm`);
      `auto` probes available binaries in priority order.
- [ ] If the configured binary is not found, channel emits `{ available: false }`.
- [ ] Tailscale `authUrl` is extracted from the status output when auth is needed and
      surfaced in the channel event so the UI can prompt the user.
- [ ] Generated TypeScript types cover the channel and commands.

## Implementation notes

Provider status commands:
- **Tailscale**: `tailscale status --json` → parse `BackendState`, `TailscaleIPs`,
  `AuthURL`.
- **WireGuard**: `wg show <iface>` (or `sudo wg show all`) → parse `endpoint` / `latest
  handshake`; connected if latest handshake < 3 min ago.
- **NM VPN**: `nmcli -t -f NAME,TYPE,STATE con show --active` → filter
  `TYPE == vpn | wireguard` and check `STATE == activated`.

Connect/disconnect:
- Tailscale: `tailscale up` / `tailscale down`.
- WireGuard: `wg-quick up <iface>` / `wg-quick down <iface>` (interface from config).
- NM VPN: `nmcli con up <name>` / `nmcli con down <name>`.

Subprocess spawning: same `std.process.Child` pattern as M13-T02, but these are short-lived
one-shot probes, not long-running processes.

## Open questions

- Should NetBird and WARP be in v1, or deferred? Their status commands differ but the
  pattern is the same.
- WireGuard requires root for `wg show` — should we use a polkit rule or document a
  `CAP_NET_ADMIN` setup in packaging?

## References

- `SERVICE_INTERFACE_MAP.md §VPN`
- M06-T01 (NM D-Bus pattern; nmcli usage)
- `src/services/README.md`
