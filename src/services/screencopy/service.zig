// Screencopy service (M08-T04).
//
// Drives wlr-screencopy-unstable-v1 via screencopy.c.
// Capture is async: the command returns a requestId immediately; the result
// arrives as a bus event once the compositor delivers the frame.
//
// IPC channels:
//   command screen.capture      { monitorId?: i64, cursor?: bool, path?: string }
//                               → { ok: bool, requestId?: u32, error?: string }
//   event   screen.captured     { requestId: u32, path: string }
//   event   screen.captureFailed { requestId: u32 }

const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const wayland = @import("../wayland/service.zig");

const c = @cImport(@cInclude("screencopy.h"));

const log = std.log.scoped(.screencopy);

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
};

var g_ctx: ?*ServiceCtx = null;

pub const ScreencopyService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !ScreencopyService {
        const manager = wayland.screencopyManager() orelse {
            log.warn("zwlr_screencopy_manager_v1 not available — screencopy service disabled", .{});
            return error.GlobalNotAvailable;
        };
        const shm_ptr = wayland.shm() orelse {
            log.warn("wl_shm not available — screencopy service disabled", .{});
            return error.GlobalNotAvailable;
        };

        if (!c.shell_screencopy_init(
            @ptrCast(@alignCast(manager)),
            @ptrCast(@alignCast(shm_ptr)),
        )) return error.ScreencopyInitFailed;

        const ctx = try allocator.create(ServiceCtx);
        ctx.* = .{ .allocator = allocator, .broker = broker };
        g_ctx = ctx;

        try broker.registerCommand("screen.capture", .{ .context = ctx, .call = handleCapture });

        log.info("screencopy service started", .{});
        return .{ .ctx = ctx };
    }

    pub fn stop(self: *ScreencopyService) void {
        c.shell_screencopy_free();
        g_ctx = null;
        self.ctx.allocator.destroy(self.ctx);
    }
};

// ---------------------------------------------------------------------------
// Command handler
// ---------------------------------------------------------------------------

fn handleCapture(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = context;

    const monitor_id: i64 = getI64(payload, "monitorId") orelse 0;
    const cursor: bool = getBool(payload, "cursor") orelse false;
    const path: []const u8 = getString(payload, "path") orelse "/tmp/zig-shell-capture.png";

    const path_z = try allocator.dupeZ(u8, path);
    defer allocator.free(path_z);

    const req_id = c.shell_screencopy_capture(
        @intCast(monitor_id),
        if (cursor) @as(c_int, 1) else @as(c_int, 0),
        path_z.ptr,
    );

    var obj: std.json.ObjectMap = .empty;
    if (req_id == 0) {
        try obj.put(allocator, "ok", .{ .bool = false });
        try obj.put(allocator, "error", .{ .string = "capture failed to start" });
    } else {
        try obj.put(allocator, "ok", .{ .bool = true });
        try obj.put(allocator, "requestId", .{ .integer = @intCast(req_id) });
    }
    return .{ .object = obj };
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn getI64(val: std.json.Value, key: []const u8) ?i64 {
    const obj = switch (val) {
        .object => |o| o,
        else => return null,
    };
    return switch (obj.get(key) orelse return null) {
        .integer => |i| i,
        .float   => |f| @intFromFloat(f),
        else => null,
    };
}

fn getBool(val: std.json.Value, key: []const u8) ?bool {
    const obj = switch (val) {
        .object => |o| o,
        else => return null,
    };
    return switch (obj.get(key) orelse return null) {
        .bool => |b| b,
        else => null,
    };
}

fn getString(val: std.json.Value, key: []const u8) ?[]const u8 {
    const obj = switch (val) {
        .object => |o| o,
        else => return null,
    };
    return switch (obj.get(key) orelse return null) {
        .string => |s| s,
        else => null,
    };
}

// ---------------------------------------------------------------------------
// Async result callback — called from C on the GLib main-loop thread
// ---------------------------------------------------------------------------

export fn zig_screencopy_on_done(request_id: u32, ok: bool, path: [*c]const u8) void {
    const ctx = g_ctx orelse return;
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    if (ok) {
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "requestId", .{ .integer = @intCast(request_id) }) catch return;
        obj.put(a, "path", .{ .string = std.mem.span(path) }) catch return;
        ctx.broker.publish("screen.captured", .{ .object = obj }) catch |err|
            log.warn("publish screen.captured: {s}", .{@errorName(err)});
    } else {
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "requestId", .{ .integer = @intCast(request_id) }) catch return;
        ctx.broker.publish("screen.captureFailed", .{ .object = obj }) catch |err|
            log.warn("publish screen.captureFailed: {s}", .{@errorName(err)});
    }
}
