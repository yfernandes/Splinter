const std = @import("std");
const builtin = @import("builtin");
// Import only the public, translate-c-safe seam. Internal C headers such as the
// WebKit IPC and GLib log adapters may include GTK/GLib/WebKit types and must
// stay C-only.
const seam = @cImport({
    @cInclude("shell.h");
});
const ipc = @import("core/ipc/broker.zig");
const config = @import("core/config/config.zig");
const logger = @import("core/log/log.zig");
const lua = @import("core/lua/lua.zig");
const dev_watcher = @import("services/dev/watcher.zig");
const output_manager = @import("core/output/manager.zig");
const hyprland = @import("services/hyprland/service.zig");
const brightness = @import("services/brightness/service.zig");
const sysstat = @import("services/sysstat/service.zig");
const power = @import("services/power/service.zig");
const audio_svc = @import("services/audio/service.zig");
const mpris_svc = @import("services/mpris/service.zig");
const network_svc = @import("services/network/service.zig");
const bluetooth_svc = @import("services/bluetooth/service.zig");
const notifications_svc = @import("services/notifications/service.zig");
const tray_svc = @import("services/tray/service.zig");
const session_lock_svc = @import("services/session_lock/service.zig");
const idle_svc = @import("services/idle/service.zig");
const toplevels_svc = @import("services/toplevels/service.zig");
const screencopy_svc = @import("services/screencopy/service.zig");
const auth_svc = @import("services/auth/service.zig");
const polkit_svc = @import("services/auth/polkit_service.zig");
const greetd_svc = @import("services/greetd/service.zig");
const popup_svc = @import("services/popup/service.zig");
const idle_inhibitor_svc = @import("services/idle_inhibitor/service.zig");
const socket_server_mod = @import("core/ipc/socket_server.zig");
const plugin_manager_mod = @import("core/plugins/manager.zig");
// Pull in zig_shell_resolve_asset export symbol (called by C's app:// handler).
comptime {
    _ = @import("core/assets/resolver.zig");
}

pub const std_options: std.Options = .{
    .log_level = .debug,
    .logFn = logger.stdLogFn,
};

const log = logger.scoped(.main);
const ipc_log = logger.scoped(.ipc);

var ipc_broker: ipc.Broker = undefined;
var ipc_broker_ready = false;
var out_mgr: output_manager.OutputManager = undefined;
var out_mgr_ready = false;
var lua_runtime: ?*lua.LuaRuntime = null;
// Atomic flag set by the SIGHUP handler; checked on the GLib timer.
var sighup_pending: std.atomic.Value(bool) = .init(false);
// Plugin IPC socket server and spawned plugin manager.
var ipc_socket_server: ?*socket_server_mod.SocketServer = null;
var ipc_plugin_manager: ?*plugin_manager_mod.PluginManager = null;

// `export fn` (not `pub fn main`) avoids pulling in Zig's start.zig/_start,
// which would collide with crt1.o's _start when zig cc links the final binary.
export fn main() c_int {
    ipc_broker = ipc.Broker.init(std.heap.page_allocator);
    ipc_broker_ready = true;
    seam.shell_set_inbound_handler(shellInbound, null);

    // Install SIGHUP handler for config reload.  The handler only sets an
    // atomic flag; the GLib timer below checks it on the main thread.
    const sa: std.posix.Sigaction = .{
        .handler = .{ .handler = @ptrCast(&handleSighup) },
        .mask = std.posix.sigemptyset(),
        .flags = std.posix.SA.RESTART,
    };
    std.posix.sigaction(std.posix.SIG.HUP, &sa, null);

    // Config lives for the process lifetime; don't defer-deinit the arena.
    var config_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const cfg = loadConfig(config_arena.allocator()) catch |err| {
        std.log.err("failed to load config: {s}", .{@errorName(err)});
        return 1;
    };
    logger.setLevel(configuredLogLevel(cfg.log_level));
    log.debug("log level set to {t}", .{cfg.log_level});
    log.debug("surfaces configured: {d}", .{cfg.surfaces.len});

    const ui_path_z = std.heap.page_allocator.dupeZ(u8, cfg.ui_path) catch |err| {
        std.log.err("failed to allocate bundle root: {s}", .{@errorName(err)});
        return 1;
    };
    seam.shell_set_bundle_root(ui_path_z.ptr);
    log.debug("bundle root: {s}", .{cfg.ui_path});

    out_mgr = output_manager.OutputManager.init(std.heap.page_allocator, cfg, &ipc_broker);
    out_mgr_ready = true;
    out_mgr.registerCommands(&ipc_broker);

    // Hyprland service (optional: absent when not running under Hyprland).
    var hypr: ?hyprland.HyprlandService = hyprland.HyprlandService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        if (err == error.NotRunningUnderHyprland) {
            log.info("hyprland service disabled (not running under Hyprland)", .{});
        } else {
            log.warn("hyprland service failed to start: {s}", .{@errorName(err)});
        }
        break :blk null;
    };
    defer if (hypr) |*h| h.stop();

    var brightness_service: ?brightness.BrightnessService = brightness.BrightnessService.start(
        std.heap.page_allocator,
        &ipc_broker,
        .{},
    ) catch |err| blk: {
        log.warn("brightness service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (brightness_service) |*svc| svc.stop();

    var sysstat_service: ?sysstat.SysstatService = sysstat.SysstatService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("sysstat service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (sysstat_service) |*svc| svc.stop();

    var power_service: ?power.PowerService = power.PowerService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("power service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (power_service) |*svc| svc.stop();

    var audio_service: ?audio_svc.AudioService = audio_svc.AudioService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("audio service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (audio_service) |*svc| svc.stop();

    var mpris_service: ?mpris_svc.MprisService = mpris_svc.MprisService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("mpris service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (mpris_service) |*svc| svc.stop();

    var network_service: ?network_svc.NetworkService = network_svc.NetworkService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("network service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (network_service) |*svc| svc.stop();

    var bluetooth_service: ?bluetooth_svc.BluetoothService = bluetooth_svc.BluetoothService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("bluetooth service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (bluetooth_service) |*svc| svc.stop();

    var notification_service: ?notifications_svc.NotificationService = notifications_svc.NotificationService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("notification service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (notification_service) |*svc| svc.stop();

    var tray_service: ?tray_svc.TrayService = tray_svc.TrayService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("tray service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (tray_service) |*svc| svc.stop();

    var session_lock_service: ?session_lock_svc.SessionLockService = session_lock_svc.SessionLockService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("session lock service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (session_lock_service) |*svc| svc.stop();

    var idle_service: ?idle_svc.IdleService = idle_svc.IdleService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("idle service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (idle_service) |*svc| svc.stop();

    var toplevels_service: ?toplevels_svc.ToplevelsService = toplevels_svc.ToplevelsService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("toplevels service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (toplevels_service) |*svc| svc.stop();

    var auth_service: ?auth_svc.AuthService = auth_svc.AuthService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("auth service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (auth_service) |*svc| svc.stop();

    var polkit_service: ?polkit_svc.PolkitService = polkit_svc.PolkitService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("polkit service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (polkit_service) |*svc| svc.stop();

    var greetd_service: ?greetd_svc.GreetdService = greetd_svc.GreetdService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        if (err == error.NotRunningUnderGreetd) {
            log.info("greetd service disabled (GREETD_SOCK not set)", .{});
        } else {
            log.warn("greetd service failed to start: {s}", .{@errorName(err)});
        }
        break :blk null;
    };
    defer if (greetd_service) |*svc| svc.stop();

    var popup_service: ?popup_svc.PopupService = popup_svc.PopupService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("popup service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (popup_service) |*svc| svc.stop();

    var idle_inhibitor_service: ?idle_inhibitor_svc.IdleInhibitorService = idle_inhibitor_svc.IdleInhibitorService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("idle inhibitor service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (idle_inhibitor_service) |*svc| svc.stop();

    var screencopy_service: ?screencopy_svc.ScreencopyService = screencopy_svc.ScreencopyService.start(
        std.heap.page_allocator,
        &ipc_broker,
    ) catch |err| blk: {
        log.warn("screencopy service failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (screencopy_service) |*svc| svc.stop();

    // Dev mode: start a bundle file-watcher that reloads the WebView on change.
    var watcher: ?dev_watcher.Watcher = startDevWatcher(cfg.ui_path);
    defer if (watcher) |*w| w.stop();

    // Wire Lua subscriptions now that all service command handlers are registered.
    if (lua_runtime) |rt| {
        rt.wireSubscriptions() catch |err|
            log.warn("lua: failed to wire subscriptions: {s}", .{@errorName(err)});
        // 500 ms GLib timer to pick up SIGHUP reload requests.
        _ = seam.shell_timer_add(500, reloadTimer, null);
    }

    // Start Unix socket server for out-of-process plugins.
    const socket_path = resolveSocketPath(std.heap.page_allocator) catch "/tmp/zig-shell/ipc.sock";
    ipc_socket_server = socket_server_mod.SocketServer.start(
        std.heap.page_allocator,
        &ipc_broker,
        socket_path,
        drainIpcOutbound,
    ) catch |err| blk: {
        log.warn("IPC socket server failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (ipc_socket_server) |ss| ss.stop();

    // Spawn declared plugins.
    ipc_plugin_manager = plugin_manager_mod.PluginManager.start(
        std.heap.page_allocator,
        cfg.plugins,
        socket_path,
    ) catch |err| blk: {
        log.warn("plugin manager failed to start: {s}", .{@errorName(err)});
        break :blk null;
    };
    defer if (ipc_plugin_manager) |pm| pm.stop();

    seam.shell_run();
    return 0;
}

// Called by C when a GdkMonitor is connected.
export fn zig_shell_monitor_added(
    id: c_int,
    connector_ptr: [*c]const u8,
    x: c_int,
    y: c_int,
    w: c_int,
    h: c_int,
    scale: f64,
) void {
    if (!out_mgr_ready or connector_ptr == null) return;
    const connector = std.mem.span(connector_ptr);
    out_mgr.onMonitorAdded(
        @intCast(id),
        connector,
        @intCast(x),
        @intCast(y),
        @intCast(w),
        @intCast(h),
        scale,
    );
    drainIpcOutbound();
}

// Called by C when a GdkMonitor is disconnected.
export fn zig_shell_monitor_removed(id: c_int) void {
    if (!out_mgr_ready) return;
    out_mgr.onMonitorRemoved(@intCast(id));
    drainIpcOutbound();
}

fn shellInbound(json_ptr: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    _ = user;
    if (!ipc_broker_ready or json_ptr == null) return;

    const json = std.mem.span(json_ptr);
    const parsed = ipc.Envelope.parse(std.heap.page_allocator, json) catch |err| {
        ipc_log.warn("dropping inbound IPC envelope: {s}", .{@errorName(err)});
        return;
    };
    defer parsed.deinit();

    ipc_broker.handle("webkit", parsed.value) catch |err| {
        ipc_log.warn("failed to handle inbound IPC envelope: {s}", .{@errorName(err)});
    };
    drainIpcOutbound();
}

fn drainIpcOutbound() void {
    while (ipc_broker.drainOne()) |item| {
        defer {
            if (item.client_id) |id| std.heap.page_allocator.free(id);
            std.heap.page_allocator.free(item.bytes);
        }

        const client_id = item.client_id orelse {
            // Broadcast (shouldn't normally happen)
            const json_z = std.heap.page_allocator.dupeZ(u8, item.bytes) catch continue;
            defer std.heap.page_allocator.free(json_z);
            seam.shell_post_to_webview(json_z.ptr);
            continue;
        };

        if (std.mem.startsWith(u8, client_id, "plugin:")) {
            if (ipc_socket_server) |ss| ss.writeToClient(client_id, item.bytes);
        } else {
            const json_z = std.heap.page_allocator.dupeZ(u8, item.bytes) catch {
                ipc_log.err("failed to allocate outbound IPC envelope", .{});
                continue;
            };
            defer std.heap.page_allocator.free(json_z);
            seam.shell_post_to_webview(json_z.ptr);
        }
    }
}

/// Try shell.lua first, then config.yaml, then built-in defaults.
fn loadConfig(arena: std.mem.Allocator) !config.Config {
    if (comptime !builtin.link_libc) return config.load(arena);

    const xdg = if (std.c.getenv("XDG_CONFIG_HOME")) |v| std.mem.span(v) else null;
    const home = if (std.c.getenv("HOME")) |v| std.mem.span(v) else null;

    // Check for shell.lua.
    if (try config.luaConfigPath(arena, xdg, home)) |lua_path| {
        const exists = blk: {
            const fd = std.posix.openat(std.posix.AT.FDCWD, lua_path, .{ .ACCMODE = .RDONLY }, 0) catch break :blk false;
            std.Io.Threaded.closeFd(fd);
            break :blk true;
        };
        if (exists) {
            log.info("loading config from {s}", .{lua_path});
            const lua_path_z = try std.heap.page_allocator.dupeZ(u8, lua_path);
            defer std.heap.page_allocator.free(lua_path_z);

            var rt = lua.LuaRuntime.init(std.heap.page_allocator, &ipc_broker) catch |err| {
                log.err("lua: failed to init VM: {s}", .{@errorName(err)});
                return err;
            };
            const cfg = rt.loadConfig(arena, lua_path_z) catch |err| {
                log.err("lua: failed to load {s}: {s}", .{ lua_path, @errorName(err) });
                rt.deinit();
                return err;
            };
            lua_runtime = rt;
            return cfg;
        }
    }

    return config.load(arena);
}

fn handleSighup(_: c_int) callconv(.c) void {
    sighup_pending.store(true, .release);
}

/// GLib timer callback — checks the SIGHUP flag and triggers a config reload.
fn reloadTimer(_: ?*anyopaque) callconv(.c) c_int {
    if (sighup_pending.swap(false, .acq_rel)) {
        log.info("SIGHUP received — reloading shell.lua", .{});
        if (lua_runtime) |rt| {
            reloadLuaConfig(rt) catch |err|
                log.err("lua: reload failed: {s}", .{@errorName(err)});
        }
    }
    return 1; // G_SOURCE_CONTINUE
}

fn reloadLuaConfig(rt: *lua.LuaRuntime) !void {
    const xdg = if (std.c.getenv("XDG_CONFIG_HOME")) |v| std.mem.span(v) else null;
    const home = if (std.c.getenv("HOME")) |v| std.mem.span(v) else null;

    var tmp = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer tmp.deinit();

    const lua_path = try config.luaConfigPath(tmp.allocator(), xdg, home) orelse return;
    const lua_path_z = try tmp.allocator().dupeZ(u8, lua_path);

    var cfg_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const new_cfg = rt.loadConfig(cfg_arena.allocator(), lua_path_z) catch |err| {
        cfg_arena.deinit();
        return err;
    };

    // Apply what can be changed at runtime without a restart.
    logger.setLevel(configuredLogLevel(new_cfg.log_level));
    log.info("config reloaded (log_level={s}; surface count={d})",
        .{ @tagName(new_cfg.log_level), new_cfg.surfaces.len });
    cfg_arena.deinit();
}

fn resolveSocketPath(allocator: std.mem.Allocator) ![]const u8 {
    if (comptime !builtin.link_libc) return "/tmp/zig-shell/ipc.sock";
    const xdg_ptr = std.c.getenv("XDG_RUNTIME_DIR");
    if (xdg_ptr) |p| {
        const xdg = std.mem.span(p);
        return std.fs.path.join(allocator, &.{ xdg, "zig-shell", "ipc.sock" });
    }
    return "/tmp/zig-shell/ipc.sock";
}

fn startDevWatcher(bundle_root: []const u8) ?dev_watcher.Watcher {
    if (comptime !builtin.link_libc) return null;
    if (std.c.getenv("ZIG_SHELL_DEV") == null) return null;
    return dev_watcher.Watcher.start(std.heap.page_allocator, bundle_root) catch |err| {
        log.warn("dev watcher failed to start: {s}", .{@errorName(err)});
        return null;
    };
}

fn configuredLogLevel(level: config.LogLevel) std.log.Level {
    return switch (level) {
        .err => .err,
        .warn => .warn,
        .info => .info,
        .debug => .debug,
    };
}
