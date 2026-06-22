---
id: M01-T03
title: WebKit message-handler transport (the seam relay)
milestone: M01
status: done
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

- [x] **JS→core:** `shell.c` registers a user-content script message handler (e.g. name
      `core`); JS `window.webkit.messageHandlers.core.postMessage(jsonString)` arrives in
      Zig as a `[]const u8` via a Zig-exported callback.
- [x] **core→JS:** a seam fn `shell_post_to_webview(const char *json)` calls
      `webkit_web_view_call_async_javascript_function` to invoke a JS dispatch hook with the
      payload as a string argument.
- [x] Both directions carry the raw envelope string untouched (no parsing in C).
- [x] The broker's `outbound` sink (M01-T02) is wired to `shell_post_to_webview`.
- [x] Inbound messages are marshalled onto the main loop before reaching the broker (they
      already arrive on it via the WebKit handler — confirm and document).
- [x] Large payloads survive the outbound path without manual JS escaping; the seam passes
      the envelope as a `GVariant` string argument instead of interpolating it into source.

## Implementation notes

- Seam additions to `shell.h` (keep GTK-free):
  ```c
  typedef void (*shell_inbound_fn)(const char *json, void *user);
  void shell_set_inbound_handler(shell_inbound_fn fn, void *user);
  void shell_post_to_webview(const char *json);
  ```
- In `src/core/ipc/webkit_transport.c`: `webkit_user_content_manager_register_script_message_handler(ucm, "core")`
  and connect `script-message-received`; pull the JS value as a string, call the registered
  Zig handler. For core→JS, prefer pushing onto a JS-side queue function
  (`window.__zigShellInbound(json)`) rather than constructing DOM — keep C dumb.
- Escaping for core→JS: use `webkit_web_view_call_async_javascript_function` with a
  `GVariant` string argument, not manual interpolation into a JavaScript source string.
  The function body stays tiny: `window.__zigShellInbound(json);`.
- Keep the relay in `src/core/ipc/webkit_transport.c`; `src/shell/surface.c` should only
  create the WebView/window and call the installer. No app logic belongs in either C file.

## Open questions

- Resolved by research: prefer `webkit_web_view_call_async_javascript_function` for core→JS.
  It is available since WebKitGTK 2.40 and is present in local `webkitgtk-6.0` 2.52.4
  headers. It accepts arguments as supported `GVariant` values, including strings, so the
  seam can pass the raw envelope as a string argument without building a manually escaped JS
  string literal. Use a tiny function body such as `window.__zigShellInbound(json);` and pass
  a string argument named `json`. Keep `webkit_web_view_evaluate_javascript` only as a
  fallback or debug option, because it would require correct JS string escaping for every
  envelope.
- JS→core remains `webkit_user_content_manager_register_script_message_handler`; docs and
  local headers both say to connect `script-message-received::<name>` before registering the
  handler to avoid a race.

## Resolution

- Added `shell_set_inbound_handler` and `shell_post_to_webview` to the GTK-free seam header.
- `src/core/ipc/webkit_transport.c` registers `window.webkit.messageHandlers.core` and
  forwards only string messages to Zig; C never parses channel or payload data.
- Core→JS uses `webkit_web_view_call_async_javascript_function` with a `json` string
  argument and a tiny body, `window.__zigShellInbound(json);`.
- A document-start user script installs a default `window.__zigShellInbound` queue so early
  outbound messages are not lost before the TypeScript client takes over.
- Inbound messages are handled on WebKit/GTK's main-loop callback path; Zig parses the
  envelope, hands it to the broker, then drains queued outbound envelopes back through the
  seam.

## References

- `src/shell/surface.c` (WebKit embed), `src/core/ipc/webkit_transport.c` (WebKit IPC relay),
  `src/shell/shell.h`
- depends on M01-T02; consumed by M01-T05
- WebKitGTK 6.0 UserContentManager / evaluate_javascript docs
- Context7 `/websites/webkitgtk_reference_webkitgtk_stable`, `WebKitWebView` docs for
  `call_async_javascript_function` and `evaluate_javascript`
- Context7 `/websites/webkitgtk_reference_webkitgtk_stable`, `WebKitUserContentManager`
  docs for `register_script_message_handler`
- Local check: `pkg-config --modversion webkitgtk-6.0` => `2.52.4`; declarations confirmed
  in `/usr/include/webkitgtk-6.0/webkit/WebKitWebView.h` and
  `/usr/include/webkitgtk-6.0/webkit/WebKitUserContentManager.h`
