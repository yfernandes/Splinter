---
id: M04-T01
title: GIO D-Bus client helper (shared foundation)
milestone: M04
status: done
priority: P0
estimate: L
depends_on: [M01-T02]
tags: [dbus, foundation, seam]
---

## Objective

A reusable Zig-facing D-Bus client built on GIO, so every D-Bus service module (UPower,
NetworkManager, BlueZ, notifications, tray, MPRIS, polkit) shares one tested layer instead of
re-deriving GVariant marshalling and signal plumbing.

## Context

- Research §4 recommends GIO (`gio-2.0`) over raw `libdbus` because GLib/GTK is already
  linked and the main loop is shared.
- GIO is C/GObject — so, per the project seam rule, the GObject-touching parts live in a thin
  C file under `src/services/dbus/` and Zig calls a clean opaque API. GVariant building/parsing is the
  fiddly part to wrap well.

## Acceptance criteria

- [x] Connect to system and session buses.
- [x] Sync + async method call helpers (destination, path, interface, method, args → reply).
- [x] Property get/get-all and a `PropertiesChanged` subscription helper.
- [x] Generic signal subscription (sender, interface, signal → callback).
- [x] ObjectManager walk + `InterfacesAdded`/`Removed` (BlueZ/NM pattern, research §1 aux).
- [x] Own a D-Bus *service name* + export an interface from introspection XML (needed by M07
      notifications and the SNI watcher/host).
- [x] GVariant ↔ Zig conversion helpers covering the signatures we actually use
      (`s,u,b,i,d,y,o,as,ay,a{sv},a(iiay),(iiibiiay)`).
- [x] Runs on the GLib main loop GTK already drives — callbacks land on the main thread, so
      publishing to the broker (M01-T02) needs no extra marshalling.

## Implementation notes

- Don't over-generalise GVariant: build typed helpers for the signatures the services need
  (enumerate them from research §3/§4/§6 and the tray/notification formats) rather than a
  universal codec.
- Keep the C shim generic (no service knowledge) — it exposes call/get/watch/own-name; all
  policy is Zig.
- This is the single biggest enabler for M05–M09; budget accordingly and test against a real
  bus (e.g. `busctl`) early.
- **Library Evaluation Note:** Native Zig D-Bus libraries like **`goose`** (by `luxluth`) were evaluated. `goose` compiles client code from XML introspection files. However, wrapping **GIO / GDBus** via the C seam remains the architecture of choice to natively share the GLib/GTK main loop and avoid cross-thread dispatching/sync complexity.

## Open questions

- Whether to lean on `gdbus-codegen`-generated proxies for stable interfaces (UPower, NM) vs
  hand-rolled generic calls. Generated proxies are less code but more C; lean generic +
  typed helpers for uniformity, revisit if a hot interface justifies a proxy.

## References

- research §4 (GIO rationale), §6 (own-name for notifications/SNI), aux §1 (ObjectManager)
- consumed by M04-T04, M05-T02, M06-T01/T02, M07-T01/T02, M09-T01
