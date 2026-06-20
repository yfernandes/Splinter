# `protocols/` — vendored Wayland protocol XML

Wayland protocol definitions we bind beyond what gtk4-layer-shell provides.
Generated into bindings at build time (`M08-T01` — via `zig-wayland` if it's good
quality, else the C `wayland-scanner`) and driven against GDK's existing
`wl_display`.

Expected contents (added in `M08`):

- `ext-session-lock-v1.xml` — screen lock
- `ext-idle-notify-v1.xml` — idle/resume
- `wlr-foreign-toplevel-management-unstable-v1.xml` — window list
- `wlr-screencopy-unstable-v1.xml` — screen capture

Empty until `M08` begins.
