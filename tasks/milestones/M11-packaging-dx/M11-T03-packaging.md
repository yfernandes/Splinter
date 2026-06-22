---
id: M11-T03
title: Daemon packaging & SDK distribution
milestone: M11
status: todo
priority: P2
estimate: M
depends_on: [M00-T01, M11-T02]
tags: [packaging, build, dx, sdk]
---

## Objective

Make the framework installable and usable by shell authors without building from source.
Two distinct distribution artifacts: (1) the **daemon binary** for end users / distro
packagers, and (2) the **TypeScript SDK** (`sdk/lib/`) for shell authors who import it into
their own UI bundles.

## Context

zig-shell is a **framework**, not a single shell. The daemon ships without a bundled UI —
shell authors supply their own bundle via `zig-shell <path-to-bundle>`. Packaging must
reflect this split:

- **Daemon** (`zig-shell` binary): what distro packages; what end users install. It does
  not embed or install `shell/` — shell authors are responsible for their own bundle.
- **SDK** (`sdk/lib/ipc-types.ts` + `sdk/lib/ipc-client.ts`): what shell authors import.
  Needs a distribution channel (npm / JSR / vendored tarball) so they can depend on it
  without cloning this repo.
- **Reference bundle** (`shell/`): distributed separately as an example/starting point for
  shell authors — not embedded in the daemon.

## Acceptance criteria

- [ ] `zig build install` produces only the daemon binary in a documented prefix; no `shell/`
      files are installed alongside it.
- [ ] SDK published or versioned in a form shell authors can import without cloning this
      repo — decide the distribution channel (npm, JSR, or versioned release tarball) and
      ship it.
- [ ] Reference bundle (`shell/`) is available as a standalone release artifact (tarball or
      repo tag) that shell authors can download and use as a starting point.
- [ ] Runtime dependency list documented (build + runtime), per distro where it differs.
- [ ] At least one packaging recipe for the daemon (PKGBUILD/AUR, or a Nix flake).
- [ ] A systemd user service / Hyprland `exec-once` example to launch the daemon.
- [ ] Versioning scheme covers both the daemon and the SDK (they may version together or
      separately — decide and document).

## Implementation notes

- The `zig cc`/`addSystemCommand` build must stay the driver; packaging wraps it, doesn't
  replace it.
- SDK distribution options ranked by effort: (1) versioned release tarball with GitHub
  releases — no registry needed; (2) JSR package — Deno-native, TypeScript-first, no build
  step; (3) npm — widest reach but requires `package.json` + possible transpile step. Pick
  the simplest that unblocks shell authors; upgrade if demand warrants.
- Pin/document the webkitgtk-6.0 vs webkit2gtk-4.1 distinction — a known footgun.
- The `shell/` path in the repo is the reference bundle, not a daemon asset. Don't add logic
  to install it automatically; document it as "fork this for your shell".

## Open questions

- AUR vs Nix flake first. Lean AUR (dev is on Arch), flake later.
- Whether daemon and SDK version together (simpler) or independently (more flexible for SDK
  consumers who upgrade the daemon separately). Lean: together for now; split when there's
  a real reason.

## References

- `build.zig`, M00-T01 (build structure), M02-T01 (asset resolution), M11-T02 (reference bundle)
