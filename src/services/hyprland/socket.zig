const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const types = @import("types.zig");
const parse = @import("parse.zig");

const log = std.log.scoped(.hyprland);

/// Resolve the socket directory from environment variables.
/// Returns an owned slice; caller must free.
/// Returns error.NotRunningUnderHyprland when not running under Hyprland or
/// when libc is not linked (e.g. pure-Zig test builds).
pub fn resolveSocketDir(allocator: std.mem.Allocator) ![]const u8 {
    if (comptime !builtin.link_libc) return error.NotRunningUnderHyprland;
    const sig_ptr = std.c.getenv("HYPRLAND_INSTANCE_SIGNATURE") orelse
        return error.NotRunningUnderHyprland;
    const sig = std.mem.span(sig_ptr);
    const xdg_ptr = std.c.getenv("XDG_RUNTIME_DIR");
    const xdg: ?[]const u8 = if (xdg_ptr) |p| std.mem.span(p) else null;
    return buildSocketDir(allocator, sig, xdg);
}

/// Build the socket directory path from components. Testable without env access.
/// Returns an owned slice; caller must free.
pub fn buildSocketDir(
    allocator: std.mem.Allocator,
    sig: []const u8,
    xdg_runtime: ?[]const u8,
) ![]const u8 {
    if (xdg_runtime) |xdg| {
        return std.fs.path.join(allocator, &.{ xdg, "hypr", sig });
    }
    return std.fs.path.join(allocator, &.{ "/tmp", "hypr", sig });
}

fn connectUnix(path: []const u8) !posix.fd_t {
    var addr: posix.sockaddr.un = .{ .path = .{0} ** 108 };
    if (path.len >= addr.path.len) return error.PathTooLong;
    @memcpy(addr.path[0..path.len], path);

    const rc_sock = posix.system.socket(
        posix.AF.UNIX,
        posix.SOCK.STREAM | posix.SOCK.CLOEXEC,
        0,
    );
    switch (posix.errno(rc_sock)) {
        .SUCCESS => {},
        else => |e| return posix.unexpectedErrno(e),
    }
    const fd: posix.fd_t = @intCast(rc_sock);
    errdefer std.Io.Threaded.closeFd(fd);

    const addr_len: posix.socklen_t = @intCast(
        @offsetOf(posix.sockaddr.un, "path") + path.len + 1,
    );
    while (true) {
        switch (posix.errno(posix.system.connect(fd, @ptrCast(&addr), addr_len))) {
            .SUCCESS => break,
            .INTR => continue,
            .NOENT, .CONNREFUSED => return error.ConnectionRefused,
            else => |e| return posix.unexpectedErrno(e),
        }
    }

    return fd;
}

fn writeAll(fd: posix.fd_t, data: []const u8) !void {
    var written: usize = 0;
    while (written < data.len) {
        const rc = posix.system.write(fd, data[written..].ptr, data.len - written);
        switch (posix.errno(rc)) {
            .SUCCESS => written += @intCast(rc),
            .INTR => {},
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

/// Send `cmd` to .socket.sock and return the full response. Caller must free.
pub fn request(allocator: std.mem.Allocator, socket_dir: []const u8, cmd: []const u8) ![]u8 {
    const path = try std.fs.path.join(allocator, &.{ socket_dir, ".socket.sock" });
    defer allocator.free(path);

    const fd = try connectUnix(path);
    defer std.Io.Threaded.closeFd(fd);

    try writeAll(fd, cmd);

    // Shutdown write end so Hyprland sees EOF and sends the response
    _ = posix.system.shutdown(fd, posix.SHUT.WR);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var buf: [4096]u8 = undefined;
    while (true) {
        const n = try posix.read(fd, &buf);
        if (n == 0) break;
        try out.appendSlice(allocator, buf[0..n]);
    }
    return out.toOwnedSlice(allocator);
}

/// Hydrate initial state from j/monitors, j/workspaces, j/clients.
/// Caller must call deinit() on the returned ParsedInitialState.
pub fn hydrate(allocator: std.mem.Allocator, socket_dir: []const u8) !types.ParsedInitialState {
    const opts: std.json.ParseOptions = .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    };

    const monitors_json = try request(allocator, socket_dir, "j/monitors");
    defer allocator.free(monitors_json);
    const monitors = try std.json.parseFromSlice([]types.Monitor, allocator, monitors_json, opts);
    errdefer monitors.deinit();

    const workspaces_json = try request(allocator, socket_dir, "j/workspaces");
    defer allocator.free(workspaces_json);
    const workspaces = try std.json.parseFromSlice([]types.Workspace, allocator, workspaces_json, opts);
    errdefer workspaces.deinit();

    const clients_json = try request(allocator, socket_dir, "j/clients");
    defer allocator.free(clients_json);
    const clients = try std.json.parseFromSlice([]types.Client, allocator, clients_json, opts);

    return .{ .monitors = monitors, .workspaces = workspaces, .clients = clients };
}

/// Called from the socket reader thread for each recognized event.
/// Slices inside `event` are borrowed from an internal line buffer and are
/// only valid for the duration of this call. Copy anything you need to keep.
pub const EventHandler = struct {
    context: *anyopaque,
    call: *const fn (context: *anyopaque, event: types.Event) void,
};

const ReaderCtx = struct {
    allocator: std.mem.Allocator,
    socket_dir: []const u8, // owned
    handler: EventHandler,
    running: std.atomic.Value(bool),
};

/// Persistent socket2 reader. Runs a background thread that reconnects on
/// socket closure (Hyprland restart) and dispatches events via EventHandler.
pub const Reader = struct {
    ctx: *ReaderCtx,
    thread: std.Thread,

    pub fn start(
        allocator: std.mem.Allocator,
        socket_dir: []const u8,
        handler: EventHandler,
    ) !Reader {
        const ctx = try allocator.create(ReaderCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator = allocator,
            .socket_dir = try allocator.dupe(u8, socket_dir),
            .handler = handler,
            .running = .init(true),
        };
        errdefer allocator.free(ctx.socket_dir);

        const thread = try std.Thread.spawn(.{}, readerThread, .{ctx});
        return .{ .ctx = ctx, .thread = thread };
    }

    /// Signal the reader to stop and block until the thread exits.
    /// The thread will unblock from poll() within 200ms.
    pub fn stop(self: *Reader) void {
        self.ctx.running.store(false, .release);
        self.thread.join();
        self.ctx.allocator.free(self.ctx.socket_dir);
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn readerThread(ctx: *ReaderCtx) void {
    while (ctx.running.load(.acquire)) {
        readLoop(ctx) catch |err| {
            if (ctx.running.load(.acquire)) {
                log.warn("socket2 read error: {s}; reconnecting in 1s", .{@errorName(err)});
            }
        };
        // Wait up to 1s before reconnecting, polling every 50ms to check running
        var waited_ms: u32 = 0;
        var empty_fds = [0]posix.pollfd{};
        while (waited_ms < 1000 and ctx.running.load(.acquire)) {
            _ = posix.poll(&empty_fds, 50) catch {};
            waited_ms += 50;
        }
    }
}

fn readLoop(ctx: *ReaderCtx) !void {
    const path = try std.fs.path.join(ctx.allocator, &.{ ctx.socket_dir, ".socket2.sock" });
    defer ctx.allocator.free(path);

    const fd = try connectUnix(path);
    defer std.Io.Threaded.closeFd(fd);

    log.info("connected to hyprland socket2", .{});

    var line_buf: std.ArrayList(u8) = .empty;
    defer line_buf.deinit(ctx.allocator);

    var read_buf: [4096]u8 = undefined;
    var fds = [_]posix.pollfd{.{ .fd = fd, .events = posix.POLL.IN, .revents = 0 }};

    while (ctx.running.load(.acquire)) {
        // 200ms timeout lets stop() unblock the thread promptly
        const ready = try posix.poll(&fds, 200);
        if (ready == 0) continue; // timeout, check running

        const err_mask: i16 = posix.POLL.ERR | posix.POLL.HUP | posix.POLL.NVAL;
        if (fds[0].revents & err_mask != 0) return; // socket error, trigger reconnect

        const n = try posix.read(fd, &read_buf);
        if (n == 0) return; // EOF = Hyprland shut down

        var chunk = read_buf[0..n];
        while (chunk.len > 0) {
            if (std.mem.indexOfScalar(u8, chunk, '\n')) |nl| {
                try line_buf.appendSlice(ctx.allocator, chunk[0..nl]);
                dispatchLine(ctx, line_buf.items);
                line_buf.clearRetainingCapacity();
                chunk = chunk[nl + 1 ..];
            } else {
                try line_buf.appendSlice(ctx.allocator, chunk);
                break;
            }
        }
    }
}

fn dispatchLine(ctx: *ReaderCtx, line: []const u8) void {
    const event = parse.parseLine(line) catch |err| {
        log.debug("dropping malformed socket2 line: {s}", .{@errorName(err)});
        return;
    };
    switch (event) {
        .unknown => {},
        else => ctx.handler.call(ctx.handler.context, event),
    }
}
