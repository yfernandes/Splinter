---
id: M10-T04
title: shell-ctl — CLI client for the IPC socket
milestone: M10
status: done
priority: P1
estimate: S
depends_on: [M01-T02]
tags: [cli, ipc, extensibility, dx]
---

## Objective

`shell-ctl` is a thin, one-shot CLI client to the daemon's IPC socket. It sends a single
command (or subscription request) and exits. It is the command-line face of the same protocol
every other client uses — not a special code path, just a different binary.

```
shell-ctl dispatch workspace 3
shell-ctl get hyprland.workspaces
shell-ctl subscribe hyprland.active_workspace   # stream events to stdout
```

## Context

- `shell-ctl` falls out naturally once the IPC socket is documented and accessible. It needs
  no new protocol machinery — just a thin client that serialises command-line args into the
  M01 envelope format, connects to the socket, sends, prints the reply, and exits.
- Primary use cases: Hyprland keybinds (`bind = $mod, 1, exec, shell-ctl dispatch workspace 1`),
  compositor scripts, integration with other tools (eww variables, waybar custom modules),
  and debugging IPC during development.
- A secondary use: `shell-ctl subscribe <channel>` streams events to stdout in JSON, which
  pipes naturally into `jq` or any other processor. This is immediately useful for shell
  authors debugging their IPC usage.

## Acceptance criteria

- [x] `shell-ctl <command> [channel] [args…]` connects to the daemon socket, sends the
      command envelope, prints the reply (JSON to stdout), and exits 0 on success, non-zero
      on error.
- [x] `shell-ctl subscribe <channel>` streams events to stdout (one JSON line per event)
      until interrupted.
- [x] Socket path is discovered from `$XDG_RUNTIME_DIR/zig-shell/ipc.sock` (same as the
      daemon publishes); overridable via `--socket` flag or `ZIG_SHELL_SOCKET` env var.
- [x] Human-readable output by default; `--json` flag forces raw JSON (useful for piping).
- [x] Error messages are actionable (e.g. "daemon not running — is zig-shell started?").
- [x] Works from Hyprland `exec` binds without a terminal (no stdin requirement).
- [ ] Documented in the M11 reference so shell authors know it exists.

## Implementation notes

- Keep it tiny. This is a pure I/O program: connect socket → write envelope → read reply →
  print → exit. No state, no GTK, no GLib.
- Write in Zig (lives in this repo at `src/cli/main.zig`) or as a small standalone binary.
  Zig is preferred for the same toolchain and zero deps.
- The `subscribe` command implies a persistent connection with an event loop; implement as a
  simple `read → print` loop, terminated by SIGINT.
- Argument parsing: Zig's stdlib `std.process.args` is sufficient; no need for a full
  argument parsing library at this scale.

## Open questions

- Whether `shell-ctl` binary ships as part of the daemon package or as a separate package.
  Lean: same package — one install, all tools.

## References

- M10-PLAN (`shell-ctl` as first-class CLI deliverable)
- M01-T02 (IPC socket / envelope protocol it speaks)
- M11-T01 (docs — `shell-ctl` reference should live in the channel/command catalogue)
