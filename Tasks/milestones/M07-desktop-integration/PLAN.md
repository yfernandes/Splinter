# M07 — Desktop Integration

> The two services that make the shell a real desktop citizen: it *receives* notifications
> from every app, and it *hosts* the system tray. Both require owning a D-Bus name and
> serving an interface (not just calling one) — exercising the export side of M04-T01.

## Goal

A working freedesktop notification server and a StatusNotifier tray host, both published on
the bus with the data and controls a UI needs to render and interact with them.

## Scope

- **Notifications:** own `org.freedesktop.Notifications`, implement `Notify`/`CloseNotification`
  /`GetCapabilities`/`GetServerInformation`, emit `NotificationClosed`/`ActionInvoked`,
  decode image hints.
- **System tray:** StatusNotifierWatcher (or host-only if one exists) + per-item
  StatusNotifierItem reading, including big-endian pixmap correction and DBusMenu.

## Decisions

- **Be the notification server** — only one can own the name; if another holds it, surface a
  clear conflict error (research §6: it's a name-ownership service).
- **Tray host-watcher pattern:** try to own `org.kde.StatusNotifierWatcher`; if taken, run as
  a host client only. Register `org.kde.StatusNotifierHost-<pid>` (research §6).
- **Pixmap endianness:** SNI `IconPixmap` and notification `image-data` are big-endian ARGB;
  convert to host order before handing bytes to the UI (research §6 swap sketch).
- **Binary images:** base64 into JSON payloads for v1 (per M01-T01 decision), revisit if perf.

## Exit criteria

- [ ] `notify-send` shows up on the bus and can be rendered + dismissed + actioned by the UI.
- [ ] Tray items from real apps appear with correct icons; left-click/menu work via DBusMenu.

## Tasks

- [ ] M07-T01 — Notification server
- [ ] M07-T02 — System tray (StatusNotifier + DBusMenu)
