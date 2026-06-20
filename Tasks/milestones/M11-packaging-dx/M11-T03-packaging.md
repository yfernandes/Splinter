---
id: M11-T03
title: Packaging & distribution
milestone: M11
status: todo
priority: P2
estimate: M
depends_on: [M00-T01]
tags: [packaging, build, dx]
---

## Objective

Make the shell installable: a reproducible build that produces the daemon and bundles `ui/`,
with documented runtime dependencies and at least one packaging recipe.

## Context

- Current build is a dev-oriented `zig cc` invocation (`build.zig`) producing
  `zig-out/bin/zig-shell`. Distribution needs an install layout, asset bundling, and
  dependency declarations.
- Runtime deps are non-trivial: gtk4, gtk4-layer-shell, webkitgtk-6.0, pipewire, gio/dbus,
  polkit, pam, wayland, plus Lua and a YAML parser (per the milestones). Some are vendored Zig
  libs (YAML, possibly `zig-wayland`/`ziglua`), some are system shared libs — document which.

## Acceptance criteria

- [ ] `zig build` install step lays out binary + `ui/` assets in a documented prefix.
- [ ] Runtime dependency list documented (build + runtime), per distro where it differs.
- [ ] At least one packaging recipe (PKGBUILD/AUR, or a Nix flake) building from source.
- [ ] A systemd user service / Hyprland `exec-once` example to launch the daemon.
- [ ] Versioning scheme + a tagged release process noted.

## Implementation notes

- Decide asset strategy: ship `ui/` as files next to the binary (simplest, theming-friendly,
  matches the custom-scheme resolver in M02-T01) vs embedding in the binary. Files win for a
  theming-centric project.
- The `zig cc`/`addSystemCommand` build (per feedback-build memory) must stay the driver;
  packaging wraps it, doesn't replace it.
- Pin/document the webkitgtk-6.0 vs webkit2gtk-4.1 distinction (GTK4 vs GTK3) — a known
  footgun from the POC.

## Open questions

- Nix flake vs AUR first. Lean AUR (the dev runs Arch per the POC environment), flake later.

## References

- `build.zig`, M00-T01 (build structure), M02-T01 (asset resolution), memory: project-poc
