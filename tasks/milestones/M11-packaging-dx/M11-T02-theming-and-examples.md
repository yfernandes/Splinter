---
id: M11-T02
title: Reference bundle: minimal working bar
milestone: M11
status: todo
priority: P1
estimate: M
depends_on: [M02-T03, M03-T03, M05-T01, M06-T01, M07-T01]
tags: [frontend, examples, dx, sdk]
---

## Objective

Ship a minimal, legible reference bundle (`shell/`) that demonstrates the framework's IPC
machinery with a simple bar — comparable in scope to Polybar. The goal is clarity, not
beauty: a new shell author should be able to read this bundle, understand how it works, and
know what is possible — not be handed a finished product.

## Context

zig-shell is a **framework**. The reference bundle shows that the framework works and gives
shell authors a concrete starting point. It does not need to be gorgeous or comprehensive.
Simple is correct here — a minimal bundle is easier to read, easier to fork, and sets honest
expectations about what the framework provides vs. what the shell author contributes.

M02-T03 intentionally left layout conventions open; this task picks *one* concrete
set of choices for the reference bundle. Those choices are a starting point, not a mandate.

## Acceptance criteria

- [ ] Bar geometry: full-width, anchored to the top of the screen, with rounded corners and
      padding inset from the left and right edges (a few pixels of breathing room).
- [ ] Left region: active workspace number, wired to the live Hyprland workspaces channel.
- [ ] Center region: clock, updated every second from the system clock.
- [ ] Right region: one or two system indicators — CPU or memory usage is enough; a network
      state icon is acceptable. Keep it to what already has a live channel; don't add new
      services just to fill space.

- [ ] Clicking anywhere on the bar opens a simple modal overlay with more system info
      (CPU, memory, uptime, whatever is already available on live channels). Clicking
      again (or pressing Escape) dismisses it.
- [ ] The bar works in M01 mock mode (fixtures) so it runs in a plain browser with no daemon.
- [ ] The bundle is intentionally plain: default browser fonts, a single neutral color
      palette in CSS variables, no external UI library. Someone reading it should be able to
      follow every line.

## Implementation notes

- Vanilla TypeScript + the IPC SDK only. No framework, no build step beyond what is already
  in the bundle toolchain. The reference bundle should prove that the SDK alone is productive.
- CSS variables for color and spacing, but keep the token set small — only what is actually
  used. This is a starting point, not a design system.
- The modal is a `<dialog>` element or a plain absolutely-positioned div; keep the
  implementation to a handful of lines.
- Right region: use whichever system channels are already live from earlier milestones.
  Do not implement new services to fill the right column — that is the shell author's job.
- Document each region with a short comment explaining what channel it uses and how to swap
  it out. That is the "guide" — inline, not a separate doc.

## Out of scope

- Multiple themes, a token design system, or a theme override path — that is future work if
  users ask for it.
- A component gallery or kitchen-sink page.
- Notification surface, Bluetooth indicator, system tray — none of these are needed to
  demonstrate the framework. Omit until a channel exists and a real use case drives it.
- A separate "fork this bundle" guide — the code should be readable enough that a guide is
  not necessary.

## Open questions

- Whether to use `<dialog>` or a plain div for the modal — `<dialog>` has better
  accessibility but adds a small amount of ceremony. Lean: use `<dialog>`.
- Whether the right region should show CPU or memory — pick whichever channel is further
  along, or show both as a single line. Not worth deciding upfront.

## References

- M02-T03 (reference skeleton to build on), M03-T03 (workspaces channel)
- M05/M06/M07 (system info channels to wire up), M11-T01 (docs)
