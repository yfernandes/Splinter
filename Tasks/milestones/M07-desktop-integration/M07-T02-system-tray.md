---
id: M07-T02
title: System tray (StatusNotifier + DBusMenu)
milestone: M07
status: todo
priority: P1
estimate: L
depends_on: [M04-T01]
tags: [tray, dbus, service]
---

## Objective

Host the system tray: track StatusNotifierItems, expose their icons/tooltips/status on the
bus, and drive their activation and context menus (DBusMenu) from the UI.

## Context

- Research §6: host-watcher pattern. Own `org.kde.StatusNotifierWatcher` at
  `/StatusNotifierWatcher` if free, else act as host only; register
  `org.kde.StatusNotifierHost-<pid>`. Items via `RegisteredStatusNotifierItems` +
  `StatusNotifierItemRegistered/Unregistered`. Per item `org.kde.StatusNotifierItem`:
  `Id`, `Title`, `Status`, `IconName`, `IconPixmap` (`a(iiay)`, big-endian ARGB), `ToolTip`,
  `Menu` (object path → `com.canonical.dbusmenu`).

## Acceptance criteria

- [ ] Watcher: try to own the name; if taken, become a host client; register our host id.
- [ ] Track items (seed from `RegisteredStatusNotifierItems`, follow register/unregister).
- [ ] Per item, read props and publish `tray.items { id, title, status, icon, tooltip }`.
- [ ] Icon resolution: prefer `IconName` (theme lookup); else decode `IconPixmap` with
      big-endian→host conversion (research §6 swap).
- [ ] Activation command `tray.activate { id, x, y }` → `Activate`/`SecondaryActivate`.
- [ ] DBusMenu: fetch the menu tree from the item's `Menu` path; publish `tray.menu`;
      command `tray.menu.click { id, itemId }` triggers the DBusMenu event.
- [ ] Live updates on `NewIcon`/`NewToolTip`/`NewStatus`.

## Implementation notes

- Endianness: the pixmap `ay` is big-endian ARGB; iterate u32 and `bigToNative` before
  emitting (research §6 sketch). Get this wrong and icons look channel-swapped.
- DBusMenu is its own protocol (`com.canonical.dbusmenu`) — `GetLayout` returns a nested
  variant tree; model it generically and let the UI render the menu (rather than a native
  GTK menu — keeps everything in the WebView).
- Owning the watcher name races with other shells; handle "name lost" by demoting to host.

## Open questions

- Render menus in the WebView vs pop a native GTK menu. WebView keeps theming consistent but
  layer-shell popup positioning is fiddly. Lean WebView; note positioning as a risk.

## References

- research §6 (SNI/watcher/host, pixmap endianness, DBusMenu), depends on M04-T01
