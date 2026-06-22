const std = @import("std");
const posix = std.posix;
const builtin = @import("builtin");
const config_mod = @import("../config/config.zig");
const seam = @cImport({
    @cInclude("shell.h");
});

const log = std.log.scoped(.plugin_manager);

const POLL_INTERVAL_MS: u32 = 2000;

extern "c" fn execvp(file: [*:0]const u8, argv: [*:null]const ?[*:0]const u8) c_int;
extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern "c" fn waitpid(pid: posix.pid_t, status: *c_int, options: c_int) posix.pid_t;
extern "c" fn fork() posix.pid_t;
extern "c" fn _exit(status: c_int) noreturn;

const WNOHANG: c_int = 1;

const PluginState = enum { running, dead };

const PluginEntry = struct {
    name: []const u8,
    binary: []const u8,
    args: []const []const u8,
    restart_on_exit: bool,
    pid: posix.pid_t,
    state: PluginState,
    socket_path: []const u8,
};

const ManagerCtx = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(PluginEntry),
    running: std.atomic.Value(bool),
    mu: std.atomic.Mutex,
};

pub const PluginManager = struct {
    ctx: *ManagerCtx,
    thread: std.Thread,
    has_thread: bool,

    pub fn start(
        allocator: std.mem.Allocator,
        plugins: []const config_mod.PluginConfig,
        socket_path: []const u8,
    ) !*PluginManager {
        const ctx = try allocator.create(ManagerCtx);
        errdefer allocator.destroy(ctx);
        ctx.* = .{
            .allocator = allocator,
            .entries = .empty,
            .running = .init(true),
            .mu = .unlocked,
        };

        for (plugins) |plug| {
            const pid = spawnPlugin(allocator, plug, socket_path) catch |err| {
                log.warn("failed to spawn plugin '{s}': {s}", .{ plug.name, @errorName(err) });
                continue;
            };

            const args_owned = try allocator.alloc([]const u8, if (plug.args) |a| a.len else 0);
            if (plug.args) |args| {
                for (args, 0..) |arg, i| args_owned[i] = try allocator.dupe(u8, arg);
            }

            try ctx.entries.append(allocator, .{
                .name = try allocator.dupe(u8, plug.name),
                .binary = try allocator.dupe(u8, plug.binary),
                .args = args_owned,
                .restart_on_exit = plug.restart_on_exit,
                .pid = pid,
                .state = .running,
                .socket_path = try allocator.dupe(u8, socket_path),
            });
            log.info("spawned plugin '{s}' (pid={d})", .{ plug.name, pid });
        }

        const self = try allocator.create(PluginManager);
        errdefer allocator.destroy(self);
        self.ctx = ctx;
        self.has_thread = ctx.entries.items.len > 0;

        if (self.has_thread) {
            self.thread = try std.Thread.spawn(.{}, pollThread, .{ctx});
        }
        return self;
    }

    pub fn stop(self: *PluginManager) void {
        const ctx = self.ctx;
        ctx.running.store(false, .release);

        if (self.has_thread) {
            self.thread.join();
        }

        const allocator = ctx.allocator;
        for (ctx.entries.items) |entry| {
            if (entry.state == .running) {
                _ = posix.system.kill(entry.pid, posix.SIG.TERM);
                var status: c_int = 0;
                var i: usize = 0;
                while (i < 50) : (i += 1) {
                    const r = waitpid(entry.pid, &status, WNOHANG);
                    if (r != 0) break;
                    sleepMs(100);
                }
            }
            freeEntry(allocator, entry);
        }
        ctx.entries.deinit(allocator);
        allocator.destroy(ctx);
        allocator.destroy(self);
    }
};

fn spawnPlugin(
    allocator: std.mem.Allocator,
    plug: config_mod.PluginConfig,
    socket_path: []const u8,
) !posix.pid_t {
    const binary_z = try allocator.dupeZ(u8, plug.binary);
    defer allocator.free(binary_z);
    const socket_path_z = try allocator.dupeZ(u8, socket_path);
    defer allocator.free(socket_path_z);

    const args = if (plug.args) |a| a else &[_][]const u8{};
    const argv_buf = try allocator.alloc(?[*:0]const u8, 1 + args.len + 1);
    defer allocator.free(argv_buf);
    const extra_strs = try allocator.alloc([:0]u8, args.len);
    defer {
        for (extra_strs) |s| allocator.free(s);
        allocator.free(extra_strs);
    }

    argv_buf[0] = binary_z.ptr;
    for (args, 0..) |arg, i| {
        const z = try allocator.dupeZ(u8, arg);
        extra_strs[i] = z;
        argv_buf[i + 1] = z.ptr;
    }
    argv_buf[1 + args.len] = null;

    const pid = fork();
    if (pid < 0) return error.ForkFailed;
    if (pid == 0) {
        _ = setenv("ZIG_SHELL_SOCKET", socket_path_z.ptr, 1);
        _ = execvp(binary_z.ptr, @ptrCast(argv_buf.ptr));
        _exit(127);
    }
    return pid;
}

fn pollThread(ctx: *ManagerCtx) void {
    while (ctx.running.load(.acquire)) {
        sleepMs(POLL_INTERVAL_MS);
        if (!ctx.running.load(.acquire)) break;

        while (!ctx.mu.tryLock()) {}
        defer ctx.mu.unlock();

        for (ctx.entries.items) |*entry| {
            if (entry.state != .running) continue;
            var status: c_int = 0;
            const r = waitpid(entry.pid, &status, WNOHANG);
            if (r == entry.pid) {
                log.warn("plugin '{s}' (pid={d}) exited", .{ entry.name, entry.pid });
                entry.state = .dead;

                if (entry.restart_on_exit) {
                    const restart_data = ctx.allocator.create(RestartData) catch continue;
                    restart_data.* = .{ .ctx = ctx, .entry_name = entry.name };
                    seam.shell_schedule_idle(doRestart, restart_data);
                }
            }
        }
    }
}

const RestartData = struct {
    ctx: *ManagerCtx,
    entry_name: []const u8,
};

fn doRestart(user_data: ?*anyopaque) callconv(.c) void {
    const rd: *RestartData = @ptrCast(@alignCast(user_data));
    defer rd.ctx.allocator.destroy(rd);

    while (!rd.ctx.mu.tryLock()) {}
    defer rd.ctx.mu.unlock();

    for (rd.ctx.entries.items) |*entry| {
        if (!std.mem.eql(u8, entry.name, rd.entry_name)) continue;
        if (entry.state != .dead) continue;

        const plug = config_mod.PluginConfig{
            .name = entry.name,
            .binary = entry.binary,
            .args = if (entry.args.len > 0) entry.args else null,
            .restart_on_exit = entry.restart_on_exit,
        };
        const pid = spawnPlugin(rd.ctx.allocator, plug, entry.socket_path) catch |err| {
            log.warn("plugin '{s}' restart failed: {s}", .{ entry.name, @errorName(err) });
            return;
        };
        entry.pid = pid;
        entry.state = .running;
        log.info("plugin '{s}' restarted (pid={d})", .{ entry.name, pid });
        return;
    }
}

fn sleepMs(ms: u32) void {
    var empty_fds = [0]posix.pollfd{};
    _ = posix.poll(&empty_fds, @intCast(ms)) catch {};
}

fn freeEntry(allocator: std.mem.Allocator, entry: PluginEntry) void {
    allocator.free(entry.name);
    allocator.free(entry.binary);
    for (entry.args) |arg| allocator.free(arg);
    allocator.free(entry.args);
    allocator.free(entry.socket_path);
}
