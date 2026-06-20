# Library Research & Seam Analysis for `zig-shell`

This document details the evaluation of external libraries, wrappers, and bindings for key technical seams in the `zig-shell` project daemon.

---

## 1. Wayland Protocol Foundation
* **Target Task:** [M08-T01-protocol-foundation.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M08-wayland-surfaces/M08-T01-protocol-foundation.md)
* **Recommended Library:** **`zig-wayland`** (by `ifreund`)
* **Verdict / Rationale:** **High Quality & Stable.** This is the de-facto standard in the Zig ecosystem for Wayland. Developed by the creator of the River window manager, it features an XML protocol scanner that compiles dynamically via Zig package manager, allowing clean type-safe bindings generation at build time. It is perfect for binding extra protocols on top of GDK's existing `wl_display` connection.
* **Alternatives Evaluated:** 
  * *Shimizu* & *Way-Z*: Native Zig client runtimes, but less mature for custom protocol generation and deep integration with existing GDK connections.

## 2. Lua Runtime Engine
* **Target Task:** [M10-T01-lua-runtime.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M10-extensibility/M10-T01-lua-runtime.md)
* **Recommended Library:** **`ziglua`** (by `natecraddock`)
* **Verdict / Rationale:** **High Quality & Active.** Ziglua provides a comprehensive, safe, and idiomatic wrapper around the Lua C API. It supports Lua 5.1–5.4, Luau, and LuaJIT. Crucially, it compiles the Lua source directly using Zig, eliminating external C dynamic library dependency issues during cross-compilation.
* **Alternatives Evaluated:**
  * *zig-luajit* / *zluajit*: Good bindings specifically for LuaJIT, but `ziglua` is more active, flexible, and handles standard Lua integration out of the box.

## 3. YAML Config Loading
* **Target Task:** [M00-T03-config-loading.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M00-foundation/M00-T03-config-loading.md)
* **Recommended Library:** **`ymlz`** (by `pwbh`)
* **Verdict / Rationale:** **Ergonomic & Lightweight.** It leverages Zig's compile-time reflection features to parse YAML strings/files directly into Zig structs. This matches the ease of use of `std.json` and minimises custom schema parsing code.
* **Alternatives Evaluated:**
  * *yaml.zig* (by `inge4pres`): High-compliance spec-matching parser (YAML 1.2.2), but slightly lower reflection ergonomics.
  * *zig-yaml* (by `kubkon`): Available via Context7, but still in active work-in-progress development.
  * *Recommendation:* Start with `ymlz`. If spec-parsing edge-cases arise, fall back to linking C `libyaml` via `@cImport`.

## 4. D-Bus Integration Helper
* **Target Task:** [M04-T01-dbus-helper.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M04-system-state/M04-T01-dbus-helper.md)
* **Recommended Library:** **GIO / GDBus** (GLib standard framework) via thin C seam
* **Verdict / Rationale:** **Architecture-Driven Choice.** Because `zig-shell` relies on GTK4 and WebKitGTK, the application already runs inside the GLib main loop. Interfacing with GIO/GDBus via a narrow C helper function guarantees perfect main loop synchronization and avoids threading/signal dispatching overhead.
* **Alternatives Evaluated:**
  * *goose* (by `luxluth`): A high-quality pure Zig D-Bus library with reflection mapping. While strong for non-GTK programs, wrapping GIO is structurally better here to maintain main-loop safety.

## 5. PipeWire Audio Service
* **Target Task:** [M05-T01-pipewire.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M05-audio-media/M05-T01-pipewire.md)
* **Recommended Library:** **C API (`libpipewire-0.3`) directly** via `@cImport`
* **Verdict / Rationale:** **Necessary for Graph Control.** The audio service requires querying the audio graph, matching endpoints, and handling complex SPA (Signal Processing Algorithm) Pod builder/parsers for volumes and default devices. 
* **Alternatives Evaluated:**
  * *zig-pipewire-stream* (by `evaleek`): A native wrapper, but only handles basic playback/recording audio streams. Direct C API linkage remains the only robust solution for node and volume state tracking.

## 6. PAM Authentication Helper
* **Target Task:** [M09-T01-pam-helper.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M09-auth-session/M09-T01-pam-helper.md)
* **Recommended Library:** **`zig-pam`** (by `AshAmetrine`) or raw **`libpam`** via `@cImport`
* **Verdict / Rationale:** **Simple C API.** PAM has a small C signature. `zig-pam` provides a tiny wrapper with helper functions for prompt conversations, but invoking the standard system `libpam` directly from the fork-per-attempt helper subprocess is also highly straightforward and keeps security-critical code minimal.

## 7. JSON Serialization
* **Target Task:** [M01-T02-zig-broker.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M01-ipc-bridge/M01-T02-zig-broker.md)
* **Recommended Library:** **Zig Standard Library (`std.json`)**
* **Verdict / Rationale:** **No external dependency needed.** The standard library's JSON support is robust, fast, and secure. Using standard structures ensures stability and avoids compilation issues.

## 8. NetworkManager (WiFi & Ethernet)
* **Target Task:** [M06-T01-networkmanager.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M06-connectivity/M06-T01-networkmanager.md)
* **Recommended Library:** **None (D-Bus API via shared helper)**
* **Verdict / Rationale:** **D-Bus interface.** NetworkManager is controlled on Linux using its standard D-Bus API (`org.freedesktop.NetworkManager`). This interface will be driven by the custom D-Bus helper ([M04-T01](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M04-system-state/M04-T01-dbus-helper.md)), which avoids complex linking to GNOME's `libnm` client library (GObject-based) or dealing with external WiFi libraries.
* **Alternatives Evaluated:** 
  * Linking against `libnm` via `@cImport`: Deemed too complex due to GObject integration and memory tracking.

## 9. Bluetooth (BlueZ)
* **Target Task:** [M06-T02-bluez.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M06-connectivity/M06-T02-bluez.md)
* **Recommended Library:** **None (D-Bus API via shared helper)**
* **Verdict / Rationale:** **D-Bus interface.** BlueZ handles devices, scanning, and pairing through D-Bus (`org.bluez`), utilizing the ObjectManager interface. Interfacing via the shared D-Bus client ([M04-T01](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M04-system-state/M04-T01-dbus-helper.md)) is the standard way to drive Bluetooth on modern Linux desktops.
* **Alternatives Evaluated:** 
  * Low-level socket interface with the kernel (`bluetooth/bluetooth.h`, etc.): Far too complex and low-level, requiring implementation of raw HCI commands.
  * Community BLE wrappers like `zble` (ConnorRigby): Focuses strictly on BLE and is currently an early-stage WIP.

## 10. TypeScript Schema Codegen (Zig↔TS IPC Boundary)
* **Target Task:** [M01-T04-typed-schema-codegen.md](file:///home/yago/projects/experiments/zig-shell/tasks/milestones/M01-ipc-bridge/M01-T04-typed-schema-codegen.md)
* **Recommended Library / Approach:** **None (Custom `@typeInfo` reflection script)**
* **Verdict / Rationale:** **Reflection-driven codegen.** While FFI-binding generators like **`zbind`** (by `nelipuu`) or **`zigport`** exist, they are designed to marshal function calls over WebAssembly or native Bun/Node-API environments. Because the project uses JSON message passing over a WebKitGTK IPC bridge (not FFI), a custom Zig tool (e.g. `src/tools/codegen.zig`) mapping Zig structs directly to TypeScript interface files using `@typeInfo` is the most flexible, standard, and lightweight solution. It keeps the core authoritative and compiles natively in the `zig build` step without third-party dependencies.
* **Alternatives Evaluated:**
  * *zbind*: Great for FFI, but introduces heavy build logic for Wasm/Node-API that is redundant for web-view message passing.
  * *JSON validation schema mapping*: Serializing to JSON schema templates and generating types using `quicktype` – evaluated as adding extra toolchain complexity compared to a direct Zig script.


