---
id: M02-T01
title: Asset delivery via custom URI scheme
milestone: M02
status: todo
priority: P0
estimate: M
depends_on: [M00-T03, M01-T03]
tags: [frontend, webkit, seam]
---

## Objective

Replace the POC's `data:text/html` load with a real bundle: the WebView loads the UI from
the `ui/` directory (resolved from config) through a custom WebKit URI scheme served by the
core, so HTML/CSS/JS/assets and ES-module imports all work.

## Context

- POC loads `data:text/html,<h1>hello shell</h1>` at `src/shell.c:33`. That can't import
  modules or load assets.
- A custom scheme keeps everything in-process (no TCP port), which suits a shipped shell.

## Acceptance criteria

- [ ] A scheme (e.g. `app://`) is registered via WebKit's
      `webkit_web_context_register_uri_scheme` / `WebKitURISchemeHandler`.
- [ ] `app://local/index.html` (and relative imports/assets) resolve to files under the
      config `ui_path`; correct MIME types served.
- [ ] Path traversal outside `ui_path` is rejected.
- [ ] The bar renders from `ui/index.html`, importing the M01 TypeScript client (compiled to
      an ES module).
- [ ] Missing UI bundle → a clear in-WebView error page, not a blank surface.

## Implementation notes

- Scheme handler registration is C (a few lines in `shell.c`), but the *file resolution +
  MIME logic* should live in Zig behind a seam fn, e.g.
  `shell.h: const char *shell_resolve_asset(const char *uri, size_t *len, const char **mime)`
  — keep policy in Zig, plumbing in C. (Or have C call a Zig-exported resolver.)
- ES modules require correct `Content-Type: text/javascript` and CORS-free same-origin —
  custom schemes are same-origin to themselves, which is what we want.
- Reuse M00-T03's resolved absolute `ui_path`.

## Open questions

- Custom scheme vs `file://` — `file://` blocks module imports/fetch under default WebKit
  security; custom scheme avoids that and gives us a resolution hook. Confirm and document.

## References

- `src/shell.c:33`, M00-T03 (ui_path), M01-T05 (client imported as module)
- WebKitGTK 6.0 URI scheme handler docs
