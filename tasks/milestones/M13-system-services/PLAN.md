# M13 — Extended System Services

> Fill the gap between what M03–M08 cover and what a real shell needs: idle inhibition,
> video recording, and compositor-level power toggles.

## Goal

Add three services that require OS or compositor access but aren't covered by earlier
milestones. Each becomes a typed IPC channel available to any shell bundle — or to any
out-of-process plugin (M10/M16).

## Context

`SERVICE_INTERFACE_MAP.md` in the repo root maps the retired Caelestia QML service layer to
the current Svelte port. Section "Native-Bound / Zig-Owned Surfaces" identifies the
services that require syscall-level or compositor-level access and cannot live in the UI
layer. This milestone ports that group into the Zig daemon.

**What is NOT here (already covered or moved):**
- Idle *notification* (ext-idle-notify-v1) → M08-T03 (done)
- Screencopy *frames* → M08-T04 (done)
- NetworkManager wifi/ethernet → M06-T01 (done)
- BlueZ Bluetooth → M06-T02 (done)
- PipeWire routing + MPRIS → M05 (done)
- VPN management → M16-T02 (reference plugin; needs no daemon-level access, CLI-only)

## Decisions

- **Idle Inhibitor** uses `zwp_idle_inhibit_manager_v1` (separate Wayland protocol from the
  ext-idle-notify-v1 used in M08-T03). The inhibitor is created/destroyed by the daemon on
  behalf of the UI; the UI holds no Wayland objects.
- **Screen Recorder** spawns an external capture process (`wf-recorder` or `ffmpeg` with
  `kmsgrab`/PipeWire source) rather than implementing capture in-process. The daemon manages
  the subprocess lifecycle and exposes start/stop/togglePause as IPC commands.
- **GameMode** is two things wired together: toggle Hyprland dynamic config knobs (animations,
  blur, shadows off) via `hyprctl keyword`, and optionally call `gamemoded`
  via `libgamemode` or `systemctl`. The IPC surface is `gameMode.enable/disable/toggle`.
- **VPN was considered here but moved to M16.** All VPN paths go through CLI process
  spawning (`tailscale`, `wg`, `nmcli`) with no Wayland or sysfs dependency — that makes
  it a natural fit for the reference plugin milestone where it demonstrates the full plugin
  pattern in a non-trivial real-world context.

## Exit criteria

- [ ] `idleInhibitor.enabled` reflects active inhibit state; `toggle/enable/disable` commands
      work from the UI and `shell-ctl`.
- [ ] Recording starts and stops cleanly; `recorder.state` (`idle/recording/paused`) is
      published on the channel.
- [ ] `gameMode.enabled` toggles Hyprland animation/blur config knobs correctly.
- [ ] All three channels are represented in the generated TypeScript types.

## Tasks

- [ ] M13-T01 — Idle Inhibitor service
- [ ] M13-T02 — Screen Recorder service
- [x] ~~M13-T03 — VPN Status service~~ (cancelled → moved to M16-T02)
- [ ] M13-T04 — GameMode toggle service
