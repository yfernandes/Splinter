---
id: M01-T03
title: WebKit message-handler transport (the seam relay)
milestone: M01
status: todo
priority: P0
estimate: L
depends_on: [M01-T02]
tags: [ipc, seam, webkit]
---

## Objective

The first concrete transport: relay envelopes across the C seam using WebKit's script
message handlers (JS→core) and JS evaluation (core→JS). This is in-process and needs no
port or socket, making it the right default for the shipped bar.

## Context

- This is the only place new FFI surface gets added to `shell.c`, and it stays generic: it
  relays opaque JSON strings, it does not know any channel or payload. The principle
  ("IPC not FFI") holds because the *application* boundary is still messages.
- `shell.h` gains a few opaque functions; `main.zig` keeps importing only `shell.h`.

## Acceptance criteria

- [ ] **JS→core:** `shell.c` registers a user-content script message handler (e.g. name
      `core`); JS `window.webkit.messageHandlers.core.postMessage(jsonString)` arrives in
      Zig as a `[]const u8` via a Zig-exported callback.
- [ ] **core→JS:** a seam fn `shell_post_to_webview(const char *json)` calls
      `webkit_web_view_evaluate_javascript` to invoke a JS dispatch hook with the payload.
- [ ] Both directions carry the raw envelope string untouched (no parsing in C).
- [ ] The broker's `outbound` sink (M01-T02) is wired to `shell_post_to_webview`.
- [ ] Inbound messages are marshalled onto the main loop before reaching the broker (they
      already arrive on it via the WebKit handler — confirm and document).
- [ ] Large payloads survive the `evaluate_javascript` path (escaping / size sanity check).

## Implementation notes

- Seam additions to `shell.h` (keep GTK-free):
  ```c
  typedef void (*shell_inbound_fn)(const char *json, void *user);
  void shell_set_inbound_handler(shell_inbound_fn fn, void *user);
  void shell_post_to_webview(const char *json);
  ```
- In `shell.c`: `webkit_user_content_manager_register_script_message_handler(ucm, "core")`
  and connect `script-message-received`; pull the JS value as a string, call the registered
  Zig handler. For core→JS, prefer pushing onto a JS-side queue function
  (`window.__zigShellInbound(json)`) rather than constructing DOM — keep C dumb.
- Escaping for `evaluate_javascript`: pass the JSON as a single string argument by building
  `window.__zigShellInbound(<json-as-js-string-literal>)`; ensure proper JS string escaping
  (or use the newer `webkit_web_view_call_async_javascript_function` with arguments to avoid
  manual escaping entirely — check webkitgtk-6.0 API). Document which API was used.
- This keeps `shell.c` to ~30 added lines of pure relay; no app logic.

## Open questions

- `evaluate_javascript` vs `call_async_javascript_function` for core→JS — the latter passes
  args without string-escaping hazards. Verify availability in webkitgtk-6.0 2.52 and prefer
  it. (Use Context7 for current WebKitGTK API when implementing.)

## References

- `src/shell.c:31` (webkit embed), `src/shell.h`
- depends on M01-T02; consumed by M01-T05
- WebKitGTK 6.0 UserContentManager / evaluate_javascript docs
