# M03 — Hyprland Integration

> The first real service module, and the proof that the bus design works. It also completes
> the **walking skeleton**: workspaces flowing from Hyprland → core → bus → a real bar
> widget. Build this immediately after M01; it shapes the service-module pattern everyone
> else copies.

## Goal

A `hyprland` service module that connects to Hyprland's two sockets, maintains live
workspace/client/monitor state, publishes it on the bus, and accepts dispatch commands from
the UI.

## Scope

- Socket path resolution + connection to `.socket.sock` (requests) and `.socket2.sock`
  (events).
- Event-stream parser; initial-state hydration via `j/` JSON queries.
- Channels: `hyprland.workspaces`, `hyprland.activeworkspace`, `hyprland.clients`,
  `hyprland.monitors`, `hyprland.activewindow`.
- Command: `hyprland.dispatch` (e.g. switch workspace, focus, exec).
- Establish the reusable **service-module shape** (init, own loop/thread, publish via broker,
  register commands, clean shutdown).

## Decisions

- **Socket path:** `HYPRLAND_INSTANCE_SIGNATURE` + `$XDG_RUNTIME_DIR/hypr/<sig>/`, fallback
  `/tmp/hypr/<sig>/` (research §1).
- **Event format:** `name>>>data`, comma-separated args; the *last* field may contain commas
  (window titles), so parse up to N−1 commas and let the last arg consume the remainder.
- **Hydration:** on connect, issue `j/monitors`, `j/workspaces`, `j/clients` to build the
  initial models, then keep them current from the event stream.
- **Threading:** follow the M01-T02 contract — socket read loop off the main thread,
  `publish` marshalled onto the main loop.

## Exit criteria

- [ ] Workspace switches in Hyprland appear in a bar widget within a frame or two.
- [ ] The bar can switch workspaces / focus windows via `hyprland.dispatch`.
- [ ] Initial state is correct on launch (no waiting for the first event).
- [ ] The service-module shape is documented as the template for M04–M09.

## Tasks

- [ ] M03-T01 — Socket connection, hydration & event parser
- [ ] M03-T02 — State model & channels (workspaces/clients/monitors)
- [ ] M03-T03 — Dispatch command handler + workspaces bar widget (skeleton completion)
