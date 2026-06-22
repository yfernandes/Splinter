# `src/shell/` — GTK shell runtime

GTK4, gtk4-layer-shell, and WebKitGTK plumbing for process lifetime and surface
creation.

- `shell.h` is the public, translate-c-safe ABI imported from Zig.
- `shell.c` owns application activation and startup.
- `surface.c` creates/destroys layer-shell WebView windows.
- `output.c` tracks `GdkMonitor` objects and reports stable monitor ids to Zig.
- `main_loop.c` exposes GLib idle/timer scheduling to service modules.

Keep application policy in Zig (`src/core/` and `src/services/`). C here is for
GObject/WebKit/layer-shell integration and narrow ABI boundaries.
