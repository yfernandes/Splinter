---
id: M12-T01
title: Popup surface: IPC command, GTK window, reference popup page
milestone: M12
status: todo
priority: P1
estimate: M
depends_on: [M11-T02]
tags: [gtk, ipc, frontend, shell]
---

## Objective

Let a UI bundle open a floating GTK window on demand via an IPC command. The window is a
plain `GtkApplicationWindow` (no layer shell) — the compositor treats it as a normal
floating toplevel the user can move and resize. Wire this up in the reference bar so
clicking the bar opens a system-info popup instead of a `<dialog>` clamped to the bar's
surface height.

## Context

Every surface today goes through `shell_create_surface()` in `src/shell/surface.c`, which
always calls `gtk_layer_init_for_window()`. A layer-shell window is anchored in place;
the user cannot move or resize it, and its WebKit view clips any content to the window
bounds. The reference bar's current `<dialog>` is therefore constrained to ~36px — it
renders nothing useful.

The fix is a separate C function that creates a `GtkApplicationWindow` without layer-shell
init, wired to a new IPC command so the TypeScript side can trigger it.

## Acceptance criteria

- [ ] New C function `shell_create_popup(uri, width, height)` in `src/shell/surface.c` —
      creates a `GtkApplicationWindow` with a WebKit view, no `gtk_layer_init_for_window`
      call, presented to the compositor as a floating XDG toplevel.
- [ ] New IPC commands in `src/core/ipc/schema.zig`:
      - `shell.popup.open` → `{ url?: string | null, width?: number | null, height?: number | null }`
      - `shell.popup.close` → `{}`
      Both reply `{ ok: boolean }`.
- [ ] Zig handler tracks the current popup handle; `.open` brings it to front if already
      open; `.close` destroys it.
- [ ] `zig build ipc-types` regenerates `sdk/lib/ipc-types.ts` to include the new commands.
- [ ] `shell/popup.html` + `shell/popup.ts` — popup page that subscribes to `system.cpu`,
      `system.memory`, `power.battery`, and `network.state` and displays them in a readable
      layout. Closes on Escape (standard window close).
- [ ] `shell/main.ts` updated: bar click sends `ipc.command('shell.popup.open', {})` instead
      of `modal.showModal()`. Remove the `<dialog>` from `shell/index.html`.
- [ ] Works in mock mode: popup opens, shows fixture data, Escape/window-close works.

## Implementation notes

- `shell_create_popup` signature suggestion:
  ```c
  void *shell_create_popup(const char *uri, int width, int height);
  ```
  Declare it in `shell.h`. The window title can be set from the URI or hardcoded to
  "zig-shell popup" for now. No need to pass a monitor — the compositor places it.

- Track the open popup in the Zig service as a `?*anyopaque` handle. On `.open`, if handle
  is non-null, call `shell_focus_window(handle)` (a one-liner wrapping `gtk_window_present`)
  instead of creating a second window. On `.close`, call `shell_destroy_surface(handle)` and
  null the pointer. When the user closes the window via the compositor, GTK fires the
  `destroy` signal — wire that to a callback that nulls the handle.

- For the `destroy` signal callback: the simplest approach is to set the handle pointer to
  null from a GLib idle callback that posts back to the Zig side. Alternatively, expose a
  `shell_set_destroy_cb(handle, cb, userdata)` helper. Either is fine — the point is that
  re-opening after a WM-close doesn't segfault.

- The popup page (`popup.html`) is a second entry point in the bundle. Add it to the esbuild
  command in `package.json`:
  ```json
  "build": "esbuild main.ts popup.ts --bundle --outdir=dist ..."
  ```
  Keep the popup page as simple as the bar: legible monospace text, same CSS variables,
  no framework.

- Default popup size: 420×280 is a reasonable starting point. Shell authors can pass `width`
  and `height` in the command if they want something different.

## Open questions

- Whether to add a `shell.popup.toggle` convenience command (open if closed, close if open)
  so the bar only needs one command. Lean: add it — it's a one-liner and avoids the bar
  needing to track popup state.
- Whether the destroy-signal → Zig nulling needs to go through the GLib main loop or can
  be done directly. Lean: GLib idle, same pattern used elsewhere for GTK→Zig callbacks.

## References

- `src/shell/surface.c` — current `shell_create_surface` and `shell_destroy_surface`
- `src/shell/shell.h` — where to declare `shell_create_popup`
- `src/core/ipc/schema.zig` — where to add the new commands
- `shell/main.ts`, `shell/index.html` — bar side changes
- M11-T02 (the reference bar this wires into)
