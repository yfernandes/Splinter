const std = @import("std");
const posix = std.posix;
const seam = @cImport({
    @cInclude("shell.h");
});
const broker_mod = @import("../../core/ipc/broker.zig");
const publish = @import("publish.zig");
const sysfs = @import("sysfs.zig");

const log = std.log.scoped(.brightness);

const SYSFS_ROOT = "/sys/class";
const POLL_MS: u32 = 1000;

pub const Options = struct {
    sysfs_root: []const u8 = SYSFS_ROOT,
    screen_device: ?[]const u8 = null,
    keyboard_device: ?[]const u8 = null,
};

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    sysfs_root: []const u8,
    screen_name: ?[]const u8,
    keyboard_name: ?[]const u8,
    running: std.atomic.Value(bool),
    publish_mu: std.atomic.Mutex,
    publish_scheduled: std.atomic.Value(bool),
};

pub const BrightnessService = struct {
    ctx: *ServiceCtx,
    thread: std.Thread,

    pub fn start(
        allocator: std.mem.Allocator,
        broker: *broker_mod.Broker,
        options: Options,
    ) !BrightnessService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .sysfs_root = try allocator.dupe(u8, options.sysfs_root),
            .screen_name = if (options.screen_device) |name| try allocator.dupe(u8, name) else null,
            .keyboard_name = if (options.keyboard_device) |name| try allocator.dupe(u8, name) else null,
            .running = .init(true),
            .publish_mu = .unlocked,
            .publish_scheduled = .init(false),
        };
        errdefer deinitCtx(ctx);

        try broker.registerCommand("brightness.set", .{
            .context = ctx,
            .call = handleSet,
        });

        publishNow(ctx);

        const thread = try std.Thread.spawn(.{}, pollThread, .{ctx});
        return .{ .ctx = ctx, .thread = thread };
    }

    pub fn stop(self: *BrightnessService) void {
        self.ctx.running.store(false, .release);
        self.thread.join();
        deinitCtx(self.ctx);
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn deinitCtx(ctx: *ServiceCtx) void {
    ctx.allocator.free(ctx.sysfs_root);
    if (ctx.screen_name) |name| ctx.allocator.free(name);
    if (ctx.keyboard_name) |name| ctx.allocator.free(name);
}

fn pollThread(ctx: *ServiceCtx) void {
    while (ctx.running.load(.acquire)) {
        waitMs(ctx, POLL_MS);
        if (!ctx.running.load(.acquire)) break;
        schedulePublish(ctx);
    }
}

fn waitMs(ctx: *ServiceCtx, total_ms: u32) void {
    var waited: u32 = 0;
    var empty_fds = [0]posix.pollfd{};
    while (waited < total_ms and ctx.running.load(.acquire)) {
        const step = @min(@as(u32, 100), total_ms - waited);
        _ = posix.poll(&empty_fds, @intCast(step)) catch {};
        waited += step;
    }
}

fn schedulePublish(ctx: *ServiceCtx) void {
    if (ctx.publish_scheduled.swap(true, .acq_rel)) return;
    seam.shell_schedule_idle(publishCallback, @ptrCast(ctx));
}

fn publishCallback(ctx_ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(ctx_ptr.?));
    ctx.publish_scheduled.store(false, .release);
    publishNow(ctx);
}

fn publishNow(ctx: *ServiceCtx) void {
    while (!ctx.publish_mu.tryLock()) {}
    defer ctx.publish_mu.unlock();

    const devices = sysfs.discover(ctx.allocator, ctx.sysfs_root, .{
        .screen_device = ctx.screen_name,
        .keyboard_device = ctx.keyboard_name,
    }) catch |err| {
        if (err != error.FileNotFound) log.debug("discover brightness devices: {s}", .{@errorName(err)});
        return;
    };
    defer sysfs.deinitDevices(ctx.allocator, devices);

    for (devices) |dev| {
        const value = sysfs.readDevice(ctx.allocator, dev) catch |err| {
            log.debug("read brightness {s}: {s}", .{ dev.name, @errorName(err) });
            continue;
        };
        switch (dev.kind) {
            .screen => publish.reading(ctx.allocator, ctx.broker, "brightness.screen", value),
            .keyboard => publish.reading(ctx.allocator, ctx.broker, "brightness.keyboard", value),
        }
    }
}

fn handleSet(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const requested = jsonFloat(payload.object.get("value").?);

    while (!ctx.publish_mu.tryLock()) {}
    defer ctx.publish_mu.unlock();

    const devices = try sysfs.discover(ctx.allocator, ctx.sysfs_root, .{
        .screen_device = ctx.screen_name,
        .keyboard_device = null,
    });
    defer sysfs.deinitDevices(ctx.allocator, devices);

    const screen = for (devices) |dev| {
        if (dev.kind == .screen) break dev;
    } else return setReply(allocator, false, null, "no screen backlight device found");

    const reading = sysfs.writeNormalized(ctx.allocator, screen, requested) catch |err| switch (err) {
        error.PermissionDenied, error.AccessDenied => return setReply(
            allocator,
            false,
            null,
            "permission denied writing backlight; add a udev rule granting the video group write access to brightness",
        ),
        else => return err,
    };

    publish.reading(ctx.allocator, ctx.broker, "brightness.screen", reading);
    return setReply(allocator, true, reading.value, null);
}

fn jsonFloat(value: std.json.Value) f64 {
    return switch (value) {
        .float => |v| v,
        .integer => |v| @floatFromInt(v),
        else => 0.0,
    };
}

fn setReply(
    allocator: std.mem.Allocator,
    ok: bool,
    value: ?f64,
    message: ?[]const u8,
) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    errdefer obj.deinit(allocator);

    const ok_key = try allocator.dupe(u8, "ok");
    errdefer allocator.free(ok_key);
    try obj.put(allocator, ok_key, .{ .bool = ok });

    const value_key = try allocator.dupe(u8, "value");
    errdefer allocator.free(value_key);
    try obj.put(allocator, value_key, if (value) |v| .{ .float = v } else .null);

    const error_key = try allocator.dupe(u8, "error");
    errdefer allocator.free(error_key);
    try obj.put(allocator, error_key, if (message) |msg| .{ .string = try allocator.dupe(u8, msg) } else .null);

    return .{ .object = obj };
}
