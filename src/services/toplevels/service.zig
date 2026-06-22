// Foreign toplevel management service (M08-T03).
//
// Drives wlr-foreign-toplevel-management-unstable-v1 via toplevels.c.
//
// IPC channels:
//   event   toplevels.list           { toplevels: [...] }    — full list on each change
//   command toplevels.activate       { id: u32 }             — request focus
//   command toplevels.close          { id: u32 }             — request close
//   command toplevels.setMaximized   { id: u32, maximized: bool }

const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const wayland = @import("../wayland/service.zig");

const c = @cImport(@cInclude("toplevels.h"));

const log = std.log.scoped(.toplevels);

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
};

var g_ctx: ?*ServiceCtx = null;

pub const ToplevelsService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !ToplevelsService {
        const manager = wayland.toplevelManager() orelse {
            log.warn("zwlr_foreign_toplevel_manager_v1 not available — toplevels service disabled", .{});
            return error.GlobalNotAvailable;
        };
        const seat = wayland.seat(); // null is tolerated; activate will fail gracefully

        if (!c.shell_toplevels_init(
            @ptrCast(@alignCast(manager)),
            if (seat) |s| @ptrCast(@alignCast(s)) else null,
        )) return error.ToplevelsInitFailed;

        const ctx = try allocator.create(ServiceCtx);
        ctx.* = .{ .allocator = allocator, .broker = broker };
        g_ctx = ctx;

        try broker.registerCommand("toplevels.activate",     .{ .context = ctx, .call = handleActivate });
        try broker.registerCommand("toplevels.close",        .{ .context = ctx, .call = handleClose });
        try broker.registerCommand("toplevels.setMaximized", .{ .context = ctx, .call = handleSetMaximized });

        log.info("toplevels service started", .{});
        return .{ .ctx = ctx };
    }

    pub fn stop(self: *ToplevelsService) void {
        c.shell_toplevels_free();
        g_ctx = null;
        self.ctx.allocator.destroy(self.ctx);
    }
};

// ---------------------------------------------------------------------------
// Command handlers
// ---------------------------------------------------------------------------

fn handleActivate(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = context;
    const id = getU32(payload, "id") orelse return commandReply(allocator, false, "missing id");
    const ok = c.shell_toplevels_activate(id);
    return commandReply(allocator, ok, if (ok) null else "no toplevel with that id");
}

fn handleClose(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = context;
    const id = getU32(payload, "id") orelse return commandReply(allocator, false, "missing id");
    const ok = c.shell_toplevels_close(id);
    return commandReply(allocator, ok, if (ok) null else "no toplevel with that id");
}

fn handleSetMaximized(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = context;
    const id = getU32(payload, "id") orelse return commandReply(allocator, false, "missing id");
    const maximized = getBool(payload, "maximized") orelse return commandReply(allocator, false, "missing maximized");
    const ok = c.shell_toplevels_set_maximized(id, maximized);
    return commandReply(allocator, ok, if (ok) null else "no toplevel with that id");
}

fn commandReply(allocator: std.mem.Allocator, ok: bool, err: ?[]const u8) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = ok });
    try obj.put(allocator, "error", if (err) |e| .{ .string = e } else .null);
    return .{ .object = obj };
}

fn getU32(val: std.json.Value, key: []const u8) ?u32 {
    const obj = switch (val) {
        .object => |o| o,
        else => return null,
    };
    const v = obj.get(key) orelse return null;
    return switch (v) {
        .integer => |i| if (i >= 0 and i <= std.math.maxInt(u32)) @intCast(i) else null,
        .float   => |f| if (f >= 0 and f <= std.math.maxInt(u32)) @intFromFloat(f) else null,
        else => null,
    };
}

fn getBool(val: std.json.Value, key: []const u8) ?bool {
    const obj = switch (val) {
        .object => |o| o,
        else => return null,
    };
    const v = obj.get(key) orelse return null;
    return switch (v) {
        .bool => |b| b,
        else => null,
    };
}

// ---------------------------------------------------------------------------
// State publishing — called from C when the list changes
// ---------------------------------------------------------------------------

fn publishList() void {
    const ctx = g_ctx orelse return;
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const count = c.shell_toplevels_count();
    var items: std.json.Array = .init(a);

    var i: u32 = 0;
    while (i < count) : (i += 1) {
        var info: c.ShellToplevelInfo = undefined;
        if (!c.shell_toplevels_get(i, &info)) continue;

        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "id",         .{ .integer = @intCast(info.id) }) catch continue;
        obj.put(a, "title",      .{ .string = std.mem.sliceTo(&info.title, 0) }) catch continue;
        obj.put(a, "appId",      .{ .string = std.mem.sliceTo(&info.app_id, 0) }) catch continue;
        obj.put(a, "minimized",  .{ .bool = info.minimized }) catch continue;
        obj.put(a, "maximized",  .{ .bool = info.maximized }) catch continue;
        obj.put(a, "activated",  .{ .bool = info.activated }) catch continue;
        obj.put(a, "fullscreen", .{ .bool = info.fullscreen }) catch continue;
        obj.put(a, "parentId",   .{ .integer = @intCast(info.parent_id) }) catch continue;
        items.append(.{ .object = obj }) catch continue;
    }

    var root: std.json.ObjectMap = .empty;
    root.put(a, "toplevels", .{ .array = items }) catch return;
    ctx.broker.publish("toplevels.list", .{ .object = root }) catch |err|
        log.warn("publish toplevels.list: {s}", .{@errorName(err)});
}

export fn zig_toplevels_changed() void {
    publishList();
}
