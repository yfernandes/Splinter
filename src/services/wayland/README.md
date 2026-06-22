# `src/services/wayland/` — Wayland protocol foundation

Piggy-backs on GDK's existing `wl_display` (no second Wayland connection).  
Attaches a `wl_registry` listener after GTK activates, binds M08 protocol  
globals, and exposes them to sibling services via typed C accessors.

## How to add a new protocol

1. **Drop the XML** into `protocols/` (e.g. `protocols/my-protocol-v1.xml`).

2. **Regenerate C bindings** using the helper script:

   ```sh
   scripts/gen-wayland-protocols.sh
   ```

   This runs `wayland-scanner` over every XML in `protocols/` and writes
   `client-header` + `private-code` outputs into `src/services/wayland/generated/`.
   Commit the generated files — they are compiled sources, not build artefacts.

3. **Include the generated header** in `wayland.c`:

   ```c
   #include "generated/my-protocol-v1-client-protocol.h"
   ```

4. **Add a field** to `ShellWaylandCtx` in `wayland.c`:

   ```c
   struct my_manager_v1 *my_manager;
   ```

5. **Bind it** in `registry_global_cb` (the `BIND` macro handles version clamping):

   ```c
   BIND("my_manager_v1", my_manager, my_manager_v1_interface, 1)
   ```

6. **Add an accessor** to `wayland.h` + `wayland.c`:

   ```c
   // wayland.h
   struct my_manager_v1 *shell_wayland_get_my_manager(ShellWaylandCtx *ctx);
   // wayland.c
   struct my_manager_v1 *shell_wayland_get_my_manager(ShellWaylandCtx *ctx) {
       return ctx ? ctx->my_manager : NULL;
   }
   ```

7. **Expose from Zig** in `service.zig` (optional — only if Zig callers need it):

   ```zig
   pub fn myManager() ?*anyopaque {
       return c.shell_wayland_get_my_manager(c.shell_wayland_get_ctx());
   }
   ```

8. **Add destroy** in `shell_wayland_free()` in `wayland.c`.

## Protocol XMLs

| File | Where |
|------|--------|
| `ext-session-lock-v1.xml` | `wayland-protocols` (staging) |
| `ext-idle-notify-v1.xml` | `wayland-protocols` (staging) |
| `wlr-foreign-toplevel-management-unstable-v1.xml` | wlroots/wlr-protocols |
| `wlr-screencopy-unstable-v1.xml` | wlroots/wlr-protocols |

## zig-wayland note

`zig-wayland` (by ifreund) provides typed Zig wrappers for all Wayland protocol  
objects and is the long-term path for M08-T02+ Zig-side protocol code.  The  
`wl.Display` cast from GDK's raw pointer is:

```zig
const display: *wl.Display = @ptrCast(@alignCast(raw_ptr));
```

For now the C-scanner path (committed generated files) is used because  
`zig-wayland`'s `Scanner` build step requires `addExecutable`, which conflicts  
with zig-shell's `addSystemCommand`-based build.  See research.md §1 for the  
full zig-wayland build adaptation notes.
