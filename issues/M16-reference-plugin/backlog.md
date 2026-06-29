# M16 — Reference Plugin: VPN Manager

> Prove the out-of-process plugin model (M10) with a non-trivial, production-quality
> plugin: a VPN manager that spans multiple providers, spawns subprocesses, handles auth
> flows, and demonstrates the full spectrum of plugin patterns — state events, command
> handling, config-driven behaviour switching, error recovery, and reconnect.

## Goal

Produce a reference plugin that is complex enough that a developer can extract every plugin
technique they need from it. Ship it as a canonical "how to write a plugin" artefact,
together with a minimal Zig helper library that handles the boring parts so plugin authors
can focus on their service logic.

**Why VPN and not something simpler:**
- It has *both* event publishing (state changes, auth URL surfacing) and command handling
  (connect, disconnect, toggle, status query) — shows the full command/reply + event pattern.
- It spawns short-lived CLI probes (`tailscale status --json`, `wg show`, `nmcli`) *and*
  tracks long-running subprocess output — both subprocess patterns in one plugin.
- Provider selection is configuration-driven — shows reading config from `shell.lua` at
  startup *and* reacting to config change events.
- Auth URL detection (Tailscale) requires extracting structured data from unstructured CLI
  output and surfacing it as a typed event — shows non-trivial output parsing.
- It requires no daemon-level access (no Wayland objects, no sysfs) — proves that
  non-trivial system services can live entirely outside the core.

## Context

Caelestia's `VPN.qml` had five provider parsers (Tailscale, NetBird, WARP, WireGuard,
generic NM VPN) with a configuration-driven dispatch table and auth URL extraction logic.
See `SERVICE_INTERFACE_MAP.md §VPN`. We implement three providers: Tailscale, WireGuard,
and NetworkManager VPN — enough to cover the common cases and demonstrate the pattern.

M10 specifies the plugin protocol. M13-T03 was originally planned for VPN as a core service
and was cancelled in favour of this milestone precisely because VPN needs no daemon-level
access and tells a better story as a plugin.

## Decisions

- **Plugin language: Zig.** Shares the envelope framing and type definitions with the
  daemon. A secondary Python skeleton in `plugins/template-python/` is a stretch goal.
- **Providers supported in v1:** Tailscale, WireGuard (via `wg-quick` / `wg show`),
  NetworkManager VPN connections. NetBird and WARP are documented as extension points but
  not implemented.
- **Provider selection:** config-driven (`vpn.provider: auto | tailscale | wireguard | nm`).
  `auto` probes available binaries in priority order at startup.
- **Status polling interval:** configurable via `vpn.pollIntervalSecs` (default 10).
  Tailscale additionally subscribes to `tailscale status --watch` for push events when
  available (reduces latency for auth URL detection).
- **Plugin lives at `plugins/vpn/`** — a standalone `zig build` project producing
  `zig-shell-vpn`.

## Exit criteria

- [ ] `vpn.state` channel event published: `{ connected: bool, provider: string,
      ip: string?, authUrl: string?, error: string? }`.
- [ ] `vpn.connect`, `vpn.disconnect`, `vpn.toggle` commands handled; each triggers an
      immediate status refresh after the action.
- [ ] `vpn.status` query command returns current state as a synchronous reply.
- [ ] Tailscale auth URL detected from `tailscale status` output and surfaced in
      `vpn.state.authUrl` so the UI can prompt the user to open a browser.
- [ ] Provider selection is config-driven; `auto` probes binaries at startup.
- [ ] Plugin reconnects to the daemon socket automatically with exponential backoff.
- [ ] Config is read from shell.lua on startup; `config.changed` events trigger re-read.
- [ ] `plugins/lib/plugin.zig` helper is usable by any future plugin — not VPN-specific.
- [ ] `plugins/template/` contains a minimal skeleton plugin (<100 lines) that compiles,
      connects, and publishes a heartbeat event.
- [ ] `docs/plugin-protocol.md` is complete and accurate enough to write a plugin from
      scratch in any language.
- [ ] Reference shell bundle (`shell/`) includes a VPN status widget using the channel.

## Tasks

- [ ] M16-T01 — Plugin SDK & protocol formalization
- [ ] M16-T02 — VPN manager plugin
