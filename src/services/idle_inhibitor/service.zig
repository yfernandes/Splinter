// Idle inhibitor service (M13-T01).
//
// Drives zwp-idle-inhibit-unstable-v1 via inhibitor.c.
// The inhibitor is a compositor-global object: once created it blocks idle
// (dim/lock/DPMS) regardless of which surface was used as the anchor.
//
// IPC channels:
//   event   idleInhibitor.state   { enabled: bool, enabledSince: i64? }
//
// IPC commands:
//   idleInhibitor.enable   — create inhibitor; publishes updated state
//   idleInhibitor.disable  — destroy inhibitor; publishes updated state
//   idleInhibitor.toggle   — enable if disabled, disable if enabled
//   idleInhibitor.isEnabled — query: returns { enabled: bool } reply

const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const wayland = @import("../wayland/service.zig");

const c = @cImport(@cInclude("inhibitor.h"));

const log = std.log.scoped(.idle_inhibitor);

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    enabled_since_ms: ?i64,
};

var g_ctx: ?*ServiceCtx = null;

pub const IdleInhibitorService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !IdleInhibitorService {
        const manager = wayland.idleInhibitManager() orelse {
            log.warn("zwp_idle_inhibit_manager_v1 not available — idle inhibitor disabled", .{});
            return error.GlobalNotAvailable;
        };
        const surface = wayland.inhibitorSurface() orelse {
            log.warn("inhibitor anchor surface not available — idle inhibitor disabled", .{});
            return error.GlobalNotAvailable;
        };

        if (!c.shell_inhibitor_init(
            @ptrCast(@alignCast(manager)),
            @ptrCast(@alignCast(surface)),
        )) return error.InhibitorInitFailed;

        const ctx = try allocator.create(ServiceCtx);
        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .enabled_since_ms = null,
        };
        g_ctx = ctx;

        try broker.registerCommand("idleInhibitor.enable", .{ .context = ctx, .call = handleEnable });
        try broker.registerCommand("idleInhibitor.disable", .{ .context = ctx, .call = handleDisable });
        try broker.registerCommand("idleInhibitor.toggle", .{ .context = ctx, .call = handleToggle });
        try broker.registerCommand("idleInhibitor.isEnabled", .{ .context = ctx, .call = handleIsEnabled });

        publishState(ctx);
        log.info("idle inhibitor service started", .{});
        return .{ .ctx = ctx };
    }

    pub fn stop(self: *IdleInhibitorService) void {
        c.shell_inhibitor_free();
        g_ctx = null;
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn publishState(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var root: std.json.ObjectMap = .empty;
    const enabled = c.shell_inhibitor_is_enabled();
    root.put(a, "enabled", .{ .bool = enabled }) catch return;
    root.put(a, "enabledSince", if (ctx.enabled_since_ms) |ts| .{ .integer = ts } else .null) catch return;
    ctx.broker.publish("idleInhibitor.state", .{ .object = root }) catch |err|
        log.warn("publish idleInhibitor.state: {s}", .{@errorName(err)});
}

fn nowMs() i64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.REALTIME, &ts);
    return ts.sec * 1000 + @divTrunc(ts.nsec, 1_000_000);
}

fn handleEnable(context: *anyopaque, _: std.mem.Allocator, _: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    if (!c.shell_inhibitor_is_enabled()) {
        _ = c.shell_inhibitor_enable();
        ctx.enabled_since_ms = nowMs();
    }
    publishState(ctx);
    return .null;
}

fn handleDisable(context: *anyopaque, _: std.mem.Allocator, _: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    if (c.shell_inhibitor_is_enabled()) {
        c.shell_inhibitor_disable();
        ctx.enabled_since_ms = null;
    }
    publishState(ctx);
    return .null;
}

fn handleToggle(context: *anyopaque, _: std.mem.Allocator, _: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    if (c.shell_inhibitor_is_enabled()) {
        c.shell_inhibitor_disable();
        ctx.enabled_since_ms = null;
    } else {
        _ = c.shell_inhibitor_enable();
        ctx.enabled_since_ms = nowMs();
    }
    publishState(ctx);
    return .null;
}

fn handleIsEnabled(context: *anyopaque, allocator: std.mem.Allocator, _: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "enabled", .{ .bool = c.shell_inhibitor_is_enabled() });
    try obj.put(allocator, "enabledSince", if (ctx.enabled_since_ms) |ts| .{ .integer = ts } else .null);
    return .{ .object = obj };
}
