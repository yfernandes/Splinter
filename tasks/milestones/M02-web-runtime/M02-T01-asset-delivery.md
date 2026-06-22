---
id: M02-T01
title: Asset delivery via custom URI scheme
milestone: M02
status: done
priority: P0
estimate: M
depends_on: [M00-T03, M01-T03]
tags: [frontend, webkit, seam]
---

## Objective

Replace the POC's `data:text/html` load with a real bundle: the daemon accepts a
user-supplied bundle path (from config or CLI argument) and serves it to the WebView through
a custom WebKit URI scheme, so HTML/CSS/JS/assets and ES-module imports all work. The
reference bundle in `shell/` is used to verify the mechanism during development.

## Context

- POC loaded `data:text/html,<h1>hello shell</h1>` directly in the WebView. That can't
  import modules or load assets.
- A custom scheme keeps everything in-process (no TCP port) and gives the core a resolution
  hook. Shell authors supply their own bundle path; the daemon doesn't ship with a bundled UI.

## Acceptance criteria

- [x] A scheme (e.g. `app://`) is registered via WebKit's
      `webkit_web_context_register_uri_scheme` / `WebKitURISchemeHandler`.
- [x] `app://local/index.html` (and relative imports/assets) resolve to files under the
      configured bundle path; correct MIME types served.
- [x] Path traversal outside the bundle root is rejected.
- [x] The reference bundle (`shell/`) loads and the M01 IPC client connects as an ES module.
- [x] Missing bundle path → a clear in-WebView error page, not a blank surface.

## Implementation notes

- Scheme handler registration is C, but the *file resolution + MIME logic* should live in
  Zig behind a seam fn, e.g.
  `shell.h: const char *shell_resolve_asset(const char *uri, size_t *len, const char **mime)`
  — keep policy in Zig, plumbing in C. (Or have C call a Zig-exported resolver.)
- ES modules require correct `Content-Type: text/javascript` and CORS-free same-origin —
  custom schemes are same-origin to themselves, which is what we want.
- Reuse M00-T03's resolved absolute `ui_path`.

## Open questions

- Custom scheme vs `file://` — `file://` blocks module imports/fetch under default WebKit
  security; custom scheme avoids that and gives us a resolution hook. Confirm and document.

## References

- `src/core/assets/`, `src/shell/surface.c`, M00-T03 (ui_path), M01-T05 (client imported as module)
- WebKitGTK 6.0 URI scheme handler docs
