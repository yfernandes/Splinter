---
id: M16-T02
title: VPN manager plugin
milestone: M16
status: todo
priority: P1
estimate: L
depends_on: [M16-T01]
tags: [plugin, vpn, network, ipc, process]
---

## Objective

Ship a `zig-shell-vpn` plugin binary that manages VPN connections across three providers
(Tailscale, WireGuard, NetworkManager VPN), demonstrating the full out-of-process plugin
pattern: subprocess management, provider-dispatch config, auth flow surfacing, command/reply
and event, and config change reactions.

## Context

Moved from M13-T03 (cancelled as core service) because VPN needs no Wayland objects, no
sysfs access, and no GObject — purely CLI subprocess + config. That makes it a better
reference plugin than a core service.

Caelestia's `VPN.qml` covered five providers with a dispatch table and auth URL extraction.
See `SERVICE_INTERFACE_MAP.md §VPN`. We implement three providers for v1.

## Acceptance criteria

**Channel and commands:**
- [ ] `vpn.state` event: `{ connected: bool, provider: string, ip: string?, authUrl: string?,
      error: string? }`.
- [ ] `vpn.connect` command: runs provider connect action → waits for state to resolve →
      publishes updated `vpn.state`.
- [ ] `vpn.disconnect` command: runs provider disconnect action → publishes updated state.
- [ ] `vpn.toggle` command: flips connected ↔ disconnected.
- [ ] `vpn.status` query command: returns current `vpn.state` as a synchronous reply
      envelope (no side effects, no subprocess spawn).

**Provider: Tailscale**
- [ ] Status probe: `tailscale status --json`; parse `BackendState`, `TailscaleIPs[0]`,
      `AuthURL` (present when auth is needed).
- [ ] Connect: `tailscale up`; disconnect: `tailscale down`.
- [ ] Auth URL is extracted and published in `vpn.state.authUrl` whenever Tailscale needs
      re-authentication; cleared when `BackendState == "Running"`.
- [ ] If `tailscale status --watch` is available (streaming JSON), subscribe to it for
      push-based updates instead of polling.

**Provider: WireGuard**
- [ ] Status probe: `wg show <iface>` → connected if `latest handshake` < 3 minutes ago.
- [ ] Connect: `wg-quick up <iface>`; disconnect: `wg-quick down <iface>`.
- [ ] Interface name read from config (`vpn.wireguard.interface`).

**Provider: NetworkManager VPN**
- [ ] Status probe: `nmcli -t -f NAME,TYPE,STATE con show --active` → filter
      `TYPE == vpn|wireguard`, check `STATE == activated`.
- [ ] Connect: `nmcli con up <name>`; disconnect: `nmcli con down <name>`.
- [ ] Connection name read from config (`vpn.nm.connection`).

**Provider selection and config:**
- [ ] `vpn.provider: auto | tailscale | wireguard | nm` — read from shell.lua at startup.
- [ ] `auto`: probe `tailscale`, `wg`, `nmcli` in that order; use first found.
- [ ] `vpn.pollIntervalSecs` (default 10) — polling interval.
- [ ] On `config.changed` event from daemon, re-read provider config and restart the
      polling loop if needed.

**Reliability:**
- [ ] Plugin reconnects to daemon socket with exponential backoff (1 s → 2 s → 4 s → 30 s
      cap) on disconnect; resets backoff on successful `plugin.registered`.
- [ ] If provider binary is absent at startup, `vpn.state` publishes
      `{ available: false, error: "provider binary not found" }`.
- [ ] Subprocess errors (non-zero exit, timeout) are caught; `vpn.state.error` is set and
      cleared on the next successful probe.

**Documentation and template:**
- [ ] `plugins/vpn/README.md` explains: how to run the plugin, config keys, which ~30 lines
      to change to support a new provider, and a quick annotated tour of the code structure.
- [ ] All channels and commands appear in generated TypeScript types (via M16-T01 SDK).

## Implementation notes

**Structure:**
```
plugins/vpn/
  build.zig
  build.zig.zon
  src/
    main.zig            ← entry: init plugin, register channels/commands, start poll loop
    provider.zig        ← Provider interface: detect(), status(), connect(), disconnect()
    tailscale.zig       ← Tailscale provider impl
    wireguard.zig       ← WireGuard provider impl
    nm.zig              ← NetworkManager VPN provider impl
    parse.zig           ← JSON/text parsers (tailscale status --json, wg show output)
  README.md
```

**Subprocess spawning:** use `std.process.Child` (Zig 0.16). For one-shot probes: spawn,
collect stdout/stderr, wait for exit. For `tailscale status --watch`: spawn with piped
stdout, read lines in a loop on a background thread, parse each JSON line, publish state
change on the broker channel when state differs from last known.

**Tailscale status JSON** (key fields):
```json
{ "BackendState": "Running|NeedsLogin|NeedsMachineAuth|Stopped|...",
  "TailscaleIPs": ["100.x.x.x", "fd7a:..."],
  "AuthURL": "https://login.tailscale.com/a/..." }
```
Parse with `std.json.parseFromSlice`.

**`wg show` output** is line-based, not JSON. Relevant lines:
```
latest handshake: 1 minute, 30 seconds ago
transfer: 1.23 MiB received, 456 KiB sent
```
Parse the `latest handshake` line: split on `:`, parse the duration string.
"3 minutes or less since last handshake" = connected heuristic (same as wg docs recommend).

**Provider interface (suggested shape in Zig):**
```zig
const Provider = struct {
    detect:     *const fn (alloc: Allocator) bool,
    status:     *const fn (alloc: Allocator) !VpnState,
    connect:    *const fn (alloc: Allocator) !void,
    disconnect: *const fn (alloc: Allocator) !void,
};
```
`main.zig` selects a `Provider` at startup and the poll loop only calls `status/connect/
disconnect` through that interface — adding a new provider is adding one struct literal.

**Config read:** use `plugin.getConfig("vpn.provider")` from the M16-T01 SDK. Block until
reply is received (the SDK wraps this synchronously). Subscribe to `config.changed` with a
callback that re-reads provider keys; if provider changes, tear down the current poll loop
and restart with the new provider.

## Open questions

- Should `tailscale status --watch` streaming mode be v1 or deferred? It reduces auth URL
  detection latency from `pollIntervalSecs` to near-instant, which is user-visible.
- WireGuard `wg show` may require root or `CAP_NET_ADMIN`. Should we document a polkit
  rule, or fall back to parsing `/proc/net/if_inet6` for existence only?
- For `vpn.connect` on Tailscale: the command returns before `BackendState` reaches
  `"Running"`. Should `vpn.connect` reply immediately and let subsequent `vpn.state` events
  show the transition, or poll until `Running` (with a timeout) before replying?

## References

- `SERVICE_INTERFACE_MAP.md §VPN`
- M13-T03 (cancelled — original scope, migrated here)
- M16-T01 (plugin SDK — `plugins/lib/plugin.zig`, config bridge, reconnect loop)
- `tailscale status --json` output schema (tailscale.com/kb/1143/cli-command)
- `wg(8)` man page — `wg show` output format
- `nmcli(1)` man page — `-t` terse output, `con show --active` fields
