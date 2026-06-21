const std = @import("std");
const posix = std.posix;
const seam = @cImport({
    @cInclude("shell.h");
});
const broker_mod = @import("../../core/ipc/broker.zig");
const parser = @import("parser.zig");

const log = std.log.scoped(.sysstat);

const POLL_MS: u32 = 2000;

// Linux statfs64 struct (x86_64 / glibc, from <bits/statfs.h>).
// We use statfs64 to guarantee 64-bit block/file counts regardless of
// _FILE_OFFSET_BITS.  Field layout verified against glibc source.
const StatFs64 = extern struct {
    f_type: c_long,
    f_bsize: c_long,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_fsid: [2]c_int,
    f_namelen: c_long,
    f_frsize: c_long,
    f_flags: c_long,
    f_spare: [4]c_long,
};

extern fn statfs64(path: [*:0]const u8, buf: *StatFs64) c_int;

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    running: std.atomic.Value(bool),
    publish_scheduled: std.atomic.Value(bool),
    // previous CPU sample — read and written only on the GLib main loop (idle callback)
    prev_cpu: ?parser.CpuSample,
};

pub const SysstatService = struct {
    ctx: *ServiceCtx,
    thread: std.Thread,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !SysstatService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        // Seed the initial CPU sample so the first published tick has a real delta.
        var buf: [8192]u8 = undefined;
        const initial_cpu: ?parser.CpuSample = blk: {
            const content = readFile("/proc/stat", &buf) catch break :blk null;
            break :blk parser.parseProcStat(content) catch null;
        };

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .running = .init(true),
            .publish_scheduled = .init(false),
            .prev_cpu = initial_cpu,
        };

        const thread = try std.Thread.spawn(.{}, pollThread, .{ctx});
        return .{ .ctx = ctx, .thread = thread };
    }

    pub fn stop(self: *SysstatService) void {
        self.ctx.running.store(false, .release);
        self.thread.join();
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn pollThread(ctx: *ServiceCtx) void {
    while (ctx.running.load(.acquire)) {
        waitMs(ctx, POLL_MS);
        if (!ctx.running.load(.acquire)) break;
        schedulePublish(ctx);
    }
}

// Sleep in 100 ms chunks via poll() with no fds, so stop() unblocks quickly.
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
    var buf: [8192]u8 = undefined;

    // CPU: compute percent from delta against previous sample
    if (readFile("/proc/stat", &buf)) |content| {
        if (parser.parseProcStat(content)) |curr| {
            const pct = if (ctx.prev_cpu) |prev| parser.cpuPercent(prev, curr) else 0.0;
            ctx.prev_cpu = curr;
            publishCpu(ctx.allocator, ctx.broker, pct);
        } else |err| log.debug("parse /proc/stat: {s}", .{@errorName(err)});
    } else |err| log.debug("read /proc/stat: {s}", .{@errorName(err)});

    // Memory
    if (readFile("/proc/meminfo", &buf)) |content| {
        if (parser.parseProcMeminfo(content)) |mem| {
            publishMemory(ctx.allocator, ctx.broker, mem);
        } else |err| log.debug("parse /proc/meminfo: {s}", .{@errorName(err)});
    } else |err| log.debug("read /proc/meminfo: {s}", .{@errorName(err)});

    // Disk: root mountpoint (default; configurable mountpoints in a future task)
    publishDisk(ctx.allocator, ctx.broker, "/");
}

fn readFile(path: []const u8, buf: []u8) ![]const u8 {
    const fd = try posix.openat(posix.AT.FDCWD, path, .{ .ACCMODE = .RDONLY }, 0);
    defer std.Io.Threaded.closeFd(fd);
    const n = try posix.read(fd, buf);
    return buf[0..n];
}

fn publishCpu(allocator: std.mem.Allocator, broker: *broker_mod.Broker, percent: f64) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "percent", .{ .float = percent }) catch return;
    broker.publish("system.cpu", .{ .object = obj }) catch |err|
        log.warn("publish system.cpu: {s}", .{@errorName(err)});
}

fn publishMemory(allocator: std.mem.Allocator, broker: *broker_mod.Broker, mem: parser.MemInfo) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const used_kb: u64 = if (mem.total_kb >= mem.available_kb) mem.total_kb - mem.available_kb else 0;
    const pct: f64 = if (mem.total_kb > 0)
        @as(f64, @floatFromInt(used_kb)) / @as(f64, @floatFromInt(mem.total_kb)) * 100.0
    else
        0.0;

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "total_kb", .{ .integer = @intCast(mem.total_kb) }) catch return;
    obj.put(a, "available_kb", .{ .integer = @intCast(mem.available_kb) }) catch return;
    obj.put(a, "used_kb", .{ .integer = @intCast(used_kb) }) catch return;
    obj.put(a, "percent", .{ .float = pct }) catch return;
    broker.publish("system.memory", .{ .object = obj }) catch |err|
        log.warn("publish system.memory: {s}", .{@errorName(err)});
}

fn publishDisk(allocator: std.mem.Allocator, broker: *broker_mod.Broker, mountpoint: [*:0]const u8) void {
    var st: StatFs64 = undefined;
    if (statfs64(mountpoint, &st) != 0) {
        log.debug("statfs64 failed for mountpoint", .{});
        return;
    }

    const frsize: u64 = @intCast(st.f_frsize);
    const total_bytes: u64 = st.f_blocks * frsize;
    const free_bytes: u64 = st.f_bavail * frsize;
    const used_bytes: u64 = if (total_bytes >= free_bytes) total_bytes - free_bytes else 0;
    const pct: f64 = if (total_bytes > 0)
        @as(f64, @floatFromInt(used_bytes)) / @as(f64, @floatFromInt(total_bytes)) * 100.0
    else
        0.0;

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const mp_slice: []const u8 = std.mem.span(mountpoint);
    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "mountpoint", .{ .string = mp_slice }) catch return;
    obj.put(a, "total_bytes", .{ .integer = @intCast(total_bytes) }) catch return;
    obj.put(a, "free_bytes", .{ .integer = @intCast(free_bytes) }) catch return;
    obj.put(a, "used_bytes", .{ .integer = @intCast(used_bytes) }) catch return;
    obj.put(a, "percent", .{ .float = pct }) catch return;
    broker.publish("system.disk", .{ .object = obj }) catch |err|
        log.warn("publish system.disk: {s}", .{@errorName(err)});
}
