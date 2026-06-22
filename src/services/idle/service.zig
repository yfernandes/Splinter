// Idle notify service (M08-T03).
//
// Drives ext-idle-notify-v1 via idle.c.
// Two default timeouts (60s, 300s) cover dim and auto-lock use cases.
// Auto-lock policy listens to idle.state on the bus and issues session.lock.
//
// IPC channels:
//   event   idle.state   { idle: bool, timeoutMs: u32 }
//                        — fires per-timeout; multiple timeouts coexist

const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const wayland = @import("../wayland/service.zig");

const c = @cImport(@cInclude("idle.h"));

const log = std.log.scoped(.idle);

// Reasonable defaults: 60s for dim, 300s for lock.
// TODO(config): make these configurable via config.yaml.
const DEFAULT_TIMEOUTS_MS = [_]u32{ 60_000, 300_000 };

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
};

var g_ctx: ?*ServiceCtx = null;

pub const IdleService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !IdleService {
        const notifier = wayland.idleNotifier() orelse {
            log.warn("ext_idle_notifier_v1 not available — idle service disabled", .{});
            return error.GlobalNotAvailable;
        };
        const seat = wayland.seat() orelse {
            log.warn("wl_seat not available — idle service disabled", .{});
            return error.GlobalNotAvailable;
        };

        if (!c.shell_idle_init(
            @ptrCast(@alignCast(notifier)),
            @ptrCast(@alignCast(seat)),
        )) return error.IdleInitFailed;

        for (DEFAULT_TIMEOUTS_MS) |ms| {
            if (!c.shell_idle_add_timeout(ms))
                log.warn("failed to register idle timeout {}ms", .{ms});
        }

        const ctx = try allocator.create(ServiceCtx);
        ctx.* = .{ .allocator = allocator, .broker = broker };
        g_ctx = ctx;

        log.info("idle service started ({d} timeouts)", .{DEFAULT_TIMEOUTS_MS.len});
        return .{ .ctx = ctx };
    }

    pub fn stop(self: *IdleService) void {
        c.shell_idle_free();
        g_ctx = null;
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn publishState(idle: bool, timeout_ms: u32) void {
    const ctx = g_ctx orelse return;
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var root: std.json.ObjectMap = .empty;
    root.put(a, "idle", .{ .bool = idle }) catch return;
    root.put(a, "timeoutMs", .{ .integer = @intCast(timeout_ms) }) catch return;
    ctx.broker.publish("idle.state", .{ .object = root }) catch |err|
        log.warn("publish idle.state: {s}", .{@errorName(err)});
}

export fn zig_idle_on_idled(timeout_ms: u32) void {
    log.info("idled (timeout {}ms)", .{timeout_ms});
    publishState(true, timeout_ms);
}

export fn zig_idle_on_resumed(timeout_ms: u32) void {
    log.info("resumed (timeout {}ms)", .{timeout_ms});
    publishState(false, timeout_ms);
}
