// Session lock service (M08-T02).
//
// Drives ext-session-lock-v1 via gtk4-layer-shell's GtkSessionLockInstance.
// IPC channels:
//   event   session.state  { locked: bool }     — published on lock/unlock/fail
//   command session.lock   {}                   — triggers compositor lock
//   command session.unlock {}                   — releases lock (M09 calls this after auth)
//
// The actual GTK/Wayland interaction lives in session_lock.c; this module owns
// the IPC schema and publishes state changes.

const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");

const c = @cImport(@cInclude("session_lock.h"));

const log = std.log.scoped(.session_lock);

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
};

// Module-level singleton — set in start(), cleared in stop().  Needed because
// the C signal callbacks call zig_session_lock_on_* as bare exports without
// a userdata context pointer.
var g_ctx: ?*ServiceCtx = null;

pub const SessionLockService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !SessionLockService {
        const ctx = try allocator.create(ServiceCtx);
        ctx.* = .{ .allocator = allocator, .broker = broker };
        g_ctx = ctx;

        try broker.registerCommand("session.lock",   .{ .context = ctx, .call = handleLock });
        try broker.registerCommand("session.unlock", .{ .context = ctx, .call = handleUnlock });

        return .{ .ctx = ctx };
    }

    pub fn stop(self: *SessionLockService) void {
        g_ctx = null;
        self.ctx.allocator.destroy(self.ctx);
    }
};

// ---------------------------------------------------------------------------
// Command handlers
// ---------------------------------------------------------------------------

fn handleLock(context: *anyopaque, allocator: std.mem.Allocator, _: std.json.Value) anyerror!std.json.Value {
    _ = context;
    const ok = c.shell_session_lock_lock();
    return reply(allocator, ok, if (ok) null else "lock request failed or compositor does not support ext-session-lock-v1");
}

fn handleUnlock(context: *anyopaque, allocator: std.mem.Allocator, _: std.json.Value) anyerror!std.json.Value {
    _ = context;
    c.shell_session_lock_unlock();
    return reply(allocator, true, null);
}

fn reply(allocator: std.mem.Allocator, ok: bool, err: ?[]const u8) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = ok });
    try obj.put(allocator, "error", if (err) |e| .{ .string = e } else .null);
    return .{ .object = obj };
}

// ---------------------------------------------------------------------------
// State publishing
// ---------------------------------------------------------------------------

fn publishState(locked: bool) void {
    const ctx = g_ctx orelse return;
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var root: std.json.ObjectMap = .empty;
    root.put(a, "locked", .{ .bool = locked }) catch return;
    ctx.broker.publish("session.state", .{ .object = root }) catch |err|
        log.warn("publish session.state: {s}", .{@errorName(err)});
}

// ---------------------------------------------------------------------------
// Zig exports — called from C GLib signal callbacks on the main-loop thread.
// ---------------------------------------------------------------------------

export fn zig_session_lock_on_locked() void {
    log.info("compositor confirmed session locked", .{});
    publishState(true);
}

export fn zig_session_lock_on_unlocked() void {
    log.info("session unlocked", .{});
    publishState(false);
}

export fn zig_session_lock_on_failed() void {
    log.warn("compositor rejected session lock request", .{});
    publishState(false);
}
