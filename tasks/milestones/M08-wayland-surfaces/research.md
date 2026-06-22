# M08 Research: Wayland Surfaces

Research findings for the open questions across M08 tasks.
Sources: protocol XML on wayland.app, gtk4-layer-shell source + installed headers (wmww/gtk4-layer-shell),
zig-wayland source (ifreund/zig-wayland), Wayland protocol XMLs on freedesktop.org.
Note: `gtk-session-lock` by Cu3PO42 is a separate GTK3-only library — not used here.

---

## 1. zig-wayland build integration (M08-T01)

**Verdict: use zig-wayland, but the build.zig integration needs adaptation.**

zig-wayland's `Scanner` is a native Zig `Build.Step`. It scans protocol XML files and emits:
- A generated `.zig` file (`scanner.result: LazyPath`) — the typed Zig bindings
- A small generated `.c` file (`scanner.addCSource(exe)`) — null-request stubs required by libwayland

The upstream pattern assumes `addExecutable` / `addModule`, which zig-shell cannot use (see CLAUDE.md build constraint). The adaptation required:

**In `build.zig`:**
```zig
const zig_wayland = b.dependency("zig_wayland", .{});
const Scanner = @import("zig-wayland").Scanner;  // loaded via b.dependency

const scanner = Scanner.create(b, .{
    // can pass .wayland_xml to override system wayland.xml if needed
});

// Add vendored protocol XMLs
scanner.addCustomProtocol(b.path("protocols/ext-session-lock-v1.xml"));
scanner.addCustomProtocol(b.path("protocols/ext-idle-notify-v1.xml"));
scanner.addCustomProtocol(b.path("protocols/wlr-foreign-toplevel-management-unstable-v1.xml"));
scanner.addCustomProtocol(b.path("protocols/wlr-screencopy-unstable-v1.xml"));

// Declare which globals to generate (name + max version)
scanner.generate("wl_seat", 5);
scanner.generate("wl_output", 4);
scanner.generate("wl_shm", 1);
scanner.generate("ext_session_lock_manager_v1", 1);
scanner.generate("ext_idle_notifier_v1", 2);
scanner.generate("zwlr_foreign_toplevel_manager_v1", 3);
scanner.generate("zwlr_screencopy_manager_v1", 3);
```

The generated `.zig` file path is at `scanner.result` (a `LazyPath`). To use with `zig cc`, one approach is to write the generated source to a fixed output directory in `zig-out/generated/` using `b.addWriteFiles` or a custom step, then reference it in the `zig cc` invocation via `-I`. The alternative is to import `scanner.result` as a module in the `zig cc` command string via `b.pathFromRoot(scanner.result.getPath(b))` — this is less clean but workable.

The generated C stubs are needed for linking. These can be emitted to a temp directory and included in the `zig cc` command as a source file.

**Practical recommendation:** pre-generate the bindings once (run `zig build` with scanner, copy the output `.zig` and `.c` files into `src/services/wayland/generated/`), commit them, and skip the scanner in the normal build. Regenerate manually when protocol XML changes. This sidesteps the `addExecutable` incompatibility entirely.

**Adopting GDK's `wl_display` pointer in zig-wayland:** `wl.Display` has no `fromC`/`fromRaw` constructor. Since `wl.Display` is declared `opaque {}`, its ABI is identical to `*wl.c.wl_display`. Cast via:
```zig
const display: *wl.Display = @ptrCast(@alignCast(raw_wl_display_ptr));
```
where `raw_wl_display_ptr` is the `*anyopaque` (or `*wl.c.wl_display`) returned from the C seam that called `gdk_wayland_display_get_wl_display`. This is safe — zig-wayland itself uses `@ptrCast` internally for the same purpose. Confirmed via zig-wayland `0.7.0-dev` source (minimum_zig_version = "0.16.0").

**Adding to `build.zig.zon`:**
```zig
.zig_wayland = .{
    .url = "git+https://github.com/ifreund/zig-wayland#<commit-hash>",
    .hash = "<run zig build and copy hash from error>",
},
```
Or vendor it like `zig-yaml`: `vendor/zig-wayland` with `.path = "vendor/zig-wayland"`.

---

## 2. GTK4/WebKit surface → ext-session-lock-v1 (M08-T02)

**This is the key technical risk. The answer: feasible, but only via gtk4-layer-shell's session lock API — not by hand.**

> **Verified on this system:** `/usr/include/gtk4-layer-shell/gtk4-session-lock.h` exists and all API below matches it exactly. Session lock is part of gtk4-layer-shell since v1.1 (`GtkSessionLockInstance`) / v1.2 (`::monitor` signal). Do not confuse with `gtk-session-lock` by Cu3PO42, which is a separate GTK3-only project.

### The core protocol constraint

`ext-session-lock-v1::get_lock_surface(wl_surface, wl_output)` has three error conditions:
- `role` — given `wl_surface` already has a role (protocol error)
- `already_constructed` — surface has a buffer attached or committed (protocol error)
- `duplicate_output` — output already has a lock surface (protocol error)

GTK4 assigns an `xdg_surface` role when a window is realized (mapped). This means any GDK-managed surface obtained via `gdk_wayland_surface_get_wl_surface()` will already have a role — passing it to `get_lock_surface` would be an immediate protocol error.

### How gtk4-layer-shell solves it for GTK4

gtk4-layer-shell ships a `libwayland-shim` (see `src/libwayland-shim.c`) that intercepts libwayland at the linker level using `dlsym(RTLD_NEXT, "wl_proxy_marshal_array_flags")`. When GTK internally calls `xdg_wm_base_get_xdg_surface(wl_surface)` to assign the xdg role, the shim intercepts it and:

1. Checks if this `wl_surface` is registered as a lock surface
2. If yes: creates the real `ext_session_lock_surface_v1` on the `wl_surface`, and hands GTK a server-side fake `xdg_surface` object (see `xdg-surface-server.c`) so GTK's internal state remains coherent
3. Also intercepts `wl_surface_commit` and `wl_surface_attach` on lock surfaces to block GTK from committing without a buffer (which would be a protocol error)
4. Does a `wl_display_roundtrip` immediately after creating the lock surface to process the initial `configure` event before GTK commits

The WebKit `WebView` is embedded in the `GtkWindow` as normal. GTK/WebKit think they have a standard window and render into it. The compositor sees a properly configured `ext_session_lock_surface_v1`.

**The shim requires link ordering:** gtk4-layer-shell must appear in the linker flags before `libwayland-client` so `RTLD_NEXT` resolves to the real libwayland symbol. In `build.zig`'s `zig cc` flags array, place `-lgtk4-layer-shell` before `-lwayland-client`. Failure to do this causes `gtk_session_lock_instance_lock()` to log a warning and return false.

### The gtk4-layer-shell session lock API (GTK4, not GTK3)

gtk4-layer-shell version 1+ includes `gtk4-session-lock.h` alongside the layer-shell API. The relevant C functions (to wrap in a C helper beside the Wayland service):

```c
#include "gtk4-session-lock.h"

// Check support
gboolean gtk_session_lock_is_supported(void);

// Lifecycle
GtkSessionLockInstance* lock = gtk_session_lock_instance_new();

// Connect signals before locking
g_signal_connect(lock, "monitor", G_CALLBACK(on_monitor), userdata);
g_signal_connect(lock, "locked",  G_CALLBACK(on_locked),  userdata);
g_signal_connect(lock, "failed",  G_CALLBACK(on_failed),  userdata);
g_signal_connect(lock, "unlocked",G_CALLBACK(on_unlocked),userdata);

gboolean ok = gtk_session_lock_instance_lock(lock);

// In the "monitor" callback — called once per monitor, and again when
// monitors are added while locked:
void on_monitor(GtkSessionLockInstance* lock, GdkMonitor* monitor, gpointer data) {
    GtkWindow* win = GTK_WINDOW(gtk_window_new());
    // Add WebView to win here. Window MUST be unrealized at this point.
    gtk_session_lock_instance_assign_window_to_monitor(lock, win, monitor);
    // ^ presents the window internally. The library owns the window lifecycle:
    //   it will call gtk_window_destroy() when the lock ends or monitor is removed.
    //   Do NOT call gtk_window_present() yourself.
}

// Unlock after auth
gtk_session_lock_instance_unlock(lock);
```

The `"locked"` signal fires only after all outputs have a committed lock surface (compositor confirmed). Publish `session.locked` only in this callback.

### What this means for zig-shell's architecture

- The GTK C helper (`src/shell/`) handles the `GtkSessionLockInstance` lifecycle
- The Zig service module publishes state to the IPC bus
- A `session.lock` command from the bus triggers `gtk_session_lock_instance_lock()`
- `session.locked` published on the `"locked"` signal
- Auth success triggers `gtk_session_lock_instance_unlock()` → `session.unlocked`
- New outputs while locked are handled automatically by the `"monitor"` signal

---

## 3. ext-idle-notify-v1 (M08-T03)

Straightforward. Full protocol summary:

**Manager:** `ext_idle_notifier_v1` (bind via registry)
- `get_idle_notification(id, timeout_ms: u32, seat: wl_seat)` — timeout in **milliseconds**
- `get_input_idle_notification(id, timeout_ms, seat)` — v2; ignores idle inhibitors, tracks raw input only

**Notification object:** `ext_idle_notification_v1`
- Event `idled` — user has been idle for the timeout duration
- Event `resumed` — user activity detected
- Protocol error if `idled` fires twice in a row, or `resumed` fires before any `idled`

**Multiple timeouts work concurrently.** You can create multiple notification objects with different timeouts on the same seat (e.g., one at 60000ms for dim, one at 300000ms for lock). Each fires independently.

**Implementation note:** the Zig service creates one notification per configured timeout, maps their handles to timeout IDs, and publishes `idle.state { idle: bool, timeoutMs: u32 }` on each event. Destruction of a notification object cancels that timer.

---

## 4. Auto-lock policy location (M08-T03 open question)

**Decision: core policy module, config-driven.**

The task already leans this direction. Rationale confirmed: idle events come from a Wayland global bound to a seat — they fire even when no bar surface is up. If the auto-lock policy lives in the UI bundle, a crashed or absent shell means the lock never fires. The core policy should:

1. Listen to `idle.state` events on the bus
2. Compare against `lock_timeout_ms` from YAML config
3. Issue `session.lock` command when the threshold is crossed
4. Cancel/debounce on `resumed`

The UI can _also_ respond to `idle.state` for dimming — but the security-critical lock must not depend on the UI being alive.

---

## 5. wlr-screencopy-unstable-v1 (M08-T04)

**Note: this protocol is deprecated** in favor of `ext-image-copy-capture-v1` (staging, broadly supported on wlroots compositors). Consider implementing the ext variant instead or alongside it. Hyprland supports both.

**Capture sequence (SHM path):**

```
1. client: zwlr_screencopy_manager_v1_capture_output(manager, overlay_cursor: i32, wl_output)
           → returns zwlr_screencopy_frame_v1

2. compositor → client: buffer(format: wl_shm.format, width, height, stride)
   compositor → client: [linux_dmabuf(…)]  ← only if DMABUF supported (v3)
   compositor → client: buffer_done        ← all buffer formats enumerated

3. client allocates wl_shm buffer:
   - fd = memfd_create(…); ftruncate(fd, stride * height)
   - pool = wl_shm_create_pool(wl_shm, fd, stride * height)
   - buf  = wl_shm_pool_create_buffer(pool, 0, width, height, stride, format)
   - ptr  = mmap(NULL, stride*height, PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0)

4. client: zwlr_screencopy_frame_v1_copy(frame, buf)

5. compositor → client: flags(y_invert: u32)  ← 1 if pixels are vertically flipped
   compositor → client: ready(tv_sec_hi, tv_sec_lo, tv_nsec)  ← success
                     OR failed()                               ← failure

6. client reads pixels from mmap'd ptr, encodes to PNG (flip if y_invert)
7. client: zwlr_screencopy_frame_v1_destroy(frame)
```

**SHM pool pattern in C (the real work):**
```c
#include <sys/mman.h>
#include <sys/memfd.h>

int fd = memfd_create("screencopy", MFD_CLOEXEC);
ftruncate(fd, stride * height);
void* data = mmap(NULL, stride * height, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
struct wl_shm_pool* pool = wl_shm_create_pool(wl_shm, fd, stride * height);
struct wl_buffer* buf = wl_shm_pool_create_buffer(pool, 0, width, height, stride, format);
wl_shm_pool_destroy(pool);
// after ready: read from data, encode, munmap, close(fd), wl_buffer_destroy(buf)
```

**`y_invert` flag:** many compositors (including wlroots) emit frames with the bottom-left as origin. Check the `flags` event — if bit 1 is set, flip rows before encoding.

**Cursor toggle:** `overlay_cursor` is an int (0 = no cursor, 1 = composite cursor into frame).

**Error states to handle:**
- `already_used` — frame object reused; destroy and create a new capture
- `invalid_buffer` — dimensions/format mismatch; reallocate matching `buffer` event params

---

## 5b. PNG encoding for screencopy

No stdlib PNG encoder in Zig 0.16. Options:
- **stb_image_write.h** (recommended) — single-header C, zero deps, easy to vendor alongside the screencopy service:
  ```c
  // stb_impl.c — compiled as part of the service
  #define STB_IMAGE_WRITE_IMPLEMENTATION
  #include "stb_image_write.h"
  ```
  Call from Zig via extern (channels comp=4 for RGBA/XRGB):
  ```zig
  extern fn stbi_write_png(filename: [*:0]const u8, w: c_int, h: c_int, comp: c_int,
                            data: *const anyopaque, stride_bytes: c_int) c_int;
  ```
- **libpng** — system dependency; not worth it when stb covers the use case.
- Pure-Zig PNG — non-trivial (DEFLATE), not recommended here.

Y-invert handling before encode: swap rows in-place (`mem[i*stride..] ↔ mem[(h-1-i)*stride..]` for i in 0..h/2).

---

## 5c. wlr-foreign-toplevel-management-unstable-v1 (M08-T03)

**Manager global:** `zwlr_foreign_toplevel_manager_v1` — Hyprland supports v3.

### Manager lifecycle
```
compositor → toplevel(handle: zwlr_foreign_toplevel_handle_v1)  -- new window exists
client     → stop()      -- stop receiving new toplevels; compositor acks with finished
compositor → finished()  -- manager is done; destroy the manager object
```

### Handle event sequence (all property events precede `done`)
```
compositor → title(string)
compositor → app_id(string)
compositor → output_enter(wl_output)
compositor → output_leave(wl_output)
compositor → state(array of uint32)     -- see enum below; sent on each change
compositor → parent(handle | null)      -- v3+; null = top-level window (no parent)
compositor → done()                     -- commit all pending state atomically
compositor → closed()                   -- window destroyed; must call destroy()
```

**State enum (uint32 values in the array):**
| Value | Name | Meaning |
|---|---|---|
| 0 | maximized | window is maximized |
| 1 | minimized | window is minimized / hidden |
| 2 | activated | window has keyboard focus |
| 3 | fullscreen | window is fullscreen |

### Control requests
```
activate(seat: wl_seat)     -- request focus; no guarantee compositor honours
close()                     -- request close; closed event follows if compositor honours
set_maximized()             unset_maximized()
set_minimized()             unset_minimized()
set_fullscreen(output?)     unset_fullscreen()    -- output is a hint, may be null
destroy()                   -- must call after closed event or when done with handle
```

### Implementation pattern
Maintain a `HashMap(handle_id → TopLevelState)` in the Zig service. On each handle:
- Accumulate `title`, `app_id`, `output_enter/leave`, `state`, `parent` into a pending struct
- On `done`: atomically replace the published state for that handle
- On `closed`: remove from map, call `destroy()` on the Wayland handle object

`closed` vs manager `finished`:
- `closed` = one specific window was destroyed → destroy that handle
- manager `finished` = compositor tearing down the manager entirely → destroy the manager

---

## 6. GDK Wayland display access

Standard GTK4 Wayland API for extracting the connection and primitives:

```c
#include <gdk/wayland/gdkwayland.h>

// Get the wl_display GDK already manages (no second connection needed)
GdkDisplay* gdk_display = gdk_display_get_default();
struct wl_display* wl_display = gdk_wayland_display_get_wl_display(gdk_display);

// Get wl_output for a monitor (needed for per-output protocols)
struct wl_output* wl_output = gdk_wayland_monitor_get_wl_output(monitor);

// Pre-flight check: does this compositor advertise a given global?
// (useful before binding — avoids SIGSEGV on missing global)
gboolean supported = gdk_wayland_display_query_registry(gdk_display, "ext_idle_notifier_v1");

// wl_seat (for idle notify)
// GTK4 does not expose wl_seat directly. Use wl_registry to enumerate seats,
// or query via gdk_display_get_seats() + GDK_WAYLAND_SEAT cast (undocumented).
// Simplest: bind wl_seat from our own registry listener on wl_display.
```

**Registry listener:** bind a `wl_registry` listener on GDK's `wl_display` after GTK's own registry roundtrip completes. Only bind *our* protocol globals — do not re-bind `wl_compositor`, `xdg_wm_base`, etc., as GTK already owns those. Binding after `gdk_display_get_default()` succeeds is safe.

**wl_seat access:** the cleanest approach is to bind `wl_seat` ourselves from our registry listener rather than trying to extract it from GDK. GTK exposes it via `GdkSeat` but extracting the raw `wl_seat*` from a `GdkWaylandSeat` requires internal headers. Binding it ourselves is cleaner and avoids unstable GDK internals.

---

## 7. Summary of decisions

| Question | Decision |
|---|---|
| zig-wayland vs wayland-scanner | Use zig-wayland; pre-generate bindings to avoid build.zig incompatibility |
| GTK4/WebKit → lock surface | Use gtk4-layer-shell's `gtk_session_lock_*` API; DIY is not viable without a libwayland shim |
| Link order for session lock | `-lgtk4-layer-shell` before `-lwayland-client` in build.zig zig cc flags |
| Auto-lock policy location | Core policy module, config-driven; UI may also listen for dimming |
| Screencopy protocol choice | Start with wlr-screencopy-unstable-v1 (v3, widely supported); note ext-image-copy-capture-v1 as future migration target |
| Screencopy buffer type | SHM (simpler, portable); DMABUF deferred |
| wl_seat access | Bind from our own registry listener, not from GDK internals |
