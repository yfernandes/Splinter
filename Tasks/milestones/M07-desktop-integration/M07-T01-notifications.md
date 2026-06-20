---
id: M07-T01
title: Notification server
milestone: M07
status: todo
priority: P1
estimate: L
depends_on: [M04-T01]
tags: [notifications, dbus, service]
---

## Objective

Implement the freedesktop notification daemon so every app's notifications flow onto the bus
for the UI to render, dismiss, and action.

## Context

- Research §6: own `org.freedesktop.Notifications` at `/org/freedesktop/Notifications`;
  methods `GetCapabilities`, `GetServerInformation`, `Notify`, `CloseNotification`; signals
  `NotificationClosed`, `ActionInvoked`. Image hint `image-data`/`image_data`/`icon_data`
  has D-Bus signature `(iiibiiay)` = width,height,rowstride,hasAlpha,bitsPerSample,channels,
  data — big-endian, needs conversion.

## Acceptance criteria

- [ ] Own the name; if already owned, fail with a clear conflict message.
- [ ] Export the interface (introspection XML via M04-T01 export support).
- [ ] `Notify` parses app name, replaces-id, icon, summary, body, actions, hints, timeout;
      assigns an id; publishes `notifications.posted`.
- [ ] `CloseNotification` + timeout expiry → emit `NotificationClosed` and publish
      `notifications.closed`.
- [ ] Action invocation from the UI → command `notifications.invoke { id, action }` → emit
      `ActionInvoked`.
- [ ] Decode `image-data` `(iiibiiay)` and `image-path`/named-icon hints into something the
      UI can display (base64 data URL or resolved path).
- [ ] `GetCapabilities` advertises what we actually support (actions, body, body-markup…).

## Implementation notes

- Server-side D-Bus (handling inbound method calls) is the new muscle here — make sure
  M04-T01's export/own-name path is solid first.
- Timeouts: a per-notification GLib timeout that closes with reason "expired".
- Persisted ids + `replaces_id` handling for updating an existing notification in place.
- Image: handle the three hint variants in priority order (image-data > image-path >
  app_icon name); convert byte order per research §6.

## Open questions

- Markup/body sanitisation: notifications can carry limited HTML-ish markup. Sanitise before
  it reaches the WebView (XSS surface!). Define an allowlist; treat untrusted body as text by
  default.

## References

- research §6 (notification server, image format), depends on M04-T01 (own-name/export)
