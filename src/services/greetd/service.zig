// Greetd greeter client service (M09-T03).
//
// Connects to the greetd Unix socket ($GREETD_SOCK) and exposes a typed IPC
// interface for driving a greeter session.
//
// Threading contract (mirrors hyprland service):
//   Reader thread reads frames from the socket, copies them into a mutex-
//   protected queue, then calls shell_schedule_idle() to drain on the GLib
//   main loop.  All state mutation and broker.publish() calls happen inside
//   drain(), on the main thread.
//
// IPC channels:
//   Events:   greetd.state  { phase, username?, message?, messageType?, errorType? }
//   Commands: greetd.authenticate { username }  → { ok, error? }
//             greetd.respond      { response? } → { ok, error? }
//             greetd.start        { cmd, env }  → { ok, error? }
//             greetd.cancel       {}            → { ok, error? }
//
// SECURITY: response text in greetd.respond is NEVER logged.

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const seam = @cImport({
    @cInclude("shell.h");
});
const broker_mod = @import("../../core/ipc/broker.zig");
const ipc = @import("ipc.zig");
const reducer = @import("reducer.zig");

const log = std.log.scoped(.greetd);

// ---------------------------------------------------------------------------
// Queued events (copies owned by the queue).
// ---------------------------------------------------------------------------

const QueuedEvent = union(enum) {
    auth_message: struct { auth_message_type: []u8, auth_message: []u8 },
    success: void,
    greetd_error: struct { error_type: []u8, description: []u8 },
    unknown_response: []u8,
    socket_closed: void,
};

fn freeQueued(allocator: std.mem.Allocator, ev: QueuedEvent) void {
    switch (ev) {
        .auth_message => |r| {
            allocator.free(r.auth_message_type);
            allocator.free(r.auth_message);
        },
        .greetd_error => |r| {
            allocator.free(r.error_type);
            allocator.free(r.description);
        },
        .unknown_response => |s| allocator.free(s),
        .success, .socket_closed => {},
    }
}

// ---------------------------------------------------------------------------
// ServiceCtx — lives on the heap; shared between main thread and reader thread.
// ---------------------------------------------------------------------------

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    socket_fd: posix.fd_t,
    state: reducer.State,
    current_username: ?[]u8,

    // Cross-thread event queue (std.atomic.Mutex is Zig 0.16's spinlock).
    queue_mu: std.atomic.Mutex,
    pending: std.ArrayList(QueuedEvent),
};

// ---------------------------------------------------------------------------
// Reader thread context — separate so the reader can signal shutdown.
// ---------------------------------------------------------------------------

const ReaderCtx = struct {
    allocator: std.mem.Allocator,
    socket_fd: posix.fd_t,
    service_ctx: *ServiceCtx,
    running: std.atomic.Value(bool),
};

// ---------------------------------------------------------------------------
// Unix socket helpers.
// ---------------------------------------------------------------------------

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

fn readExact(fd: posix.fd_t, buf: []u8) !void {
    var got: usize = 0;
    while (got < buf.len) {
        const rc = posix.system.read(fd, buf[got..].ptr, buf.len - got);
        switch (posix.errno(rc)) {
            .SUCCESS => {
                const n: usize = @intCast(rc);
                if (n == 0) return error.EndOfFile;
                got += n;
            },
            .INTR => {},
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

fn sendRequest(allocator: std.mem.Allocator, fd: posix.fd_t, req: ipc.Request) !void {
    const frame = try ipc.encodeRequest(allocator, req);
    defer allocator.free(frame);
    try writeAll(fd, frame);
}

// ---------------------------------------------------------------------------
// Reader thread — reads frames from the socket, enqueues events.
// ---------------------------------------------------------------------------

fn readerThread(ctx: *ReaderCtx) void {
    defer std.Io.Threaded.closeFd(ctx.socket_fd);

    while (ctx.running.load(.acquire)) {
        // Read 4-byte length prefix.
        var len_buf: [4]u8 = undefined;
        readExact(ctx.socket_fd, &len_buf) catch |err| {
            if (ctx.running.load(.acquire)) {
                log.warn("greetd socket read error (length): {s}", .{@errorName(err)});
            }
            enqueueAndSchedule(ctx.service_ctx, .socket_closed);
            return;
        };

        const frame_len = ipc.readFrameLength(&len_buf) catch |err| {
            log.warn("greetd frame length error: {s}", .{@errorName(err)});
            enqueueAndSchedule(ctx.service_ctx, .socket_closed);
            return;
        };

        // Read payload.
        const payload = ctx.allocator.alloc(u8, frame_len) catch {
            log.warn("greetd OOM reading frame ({d} bytes)", .{frame_len});
            enqueueAndSchedule(ctx.service_ctx, .socket_closed);
            return;
        };
        defer ctx.allocator.free(payload);

        readExact(ctx.socket_fd, payload) catch |err| {
            if (ctx.running.load(.acquire)) {
                log.warn("greetd socket read error (payload): {s}", .{@errorName(err)});
            }
            enqueueAndSchedule(ctx.service_ctx, .socket_closed);
            return;
        };

        // Decode and enqueue.
        const resp = ipc.decodeResponse(ctx.allocator, payload) catch |err| {
            log.warn("greetd decode error: {s}", .{@errorName(err)});
            continue;
        };

        const ev: QueuedEvent = switch (resp) {
            .auth_message => |r| .{ .auth_message = .{
                .auth_message_type = r.auth_message_type,
                .auth_message = r.auth_message,
            } },
            .success => .success,
            .@"error" => |r| .{ .greetd_error = .{
                .error_type = r.error_type,
                .description = r.description,
            } },
            .unknown => |s| .{ .unknown_response = s },
        };
        // resp fields are now owned by ev — don't call ipc.freeResponse.

        enqueueAndSchedule(ctx.service_ctx, ev);
    }
}

fn enqueueAndSchedule(ctx: *ServiceCtx, ev: QueuedEvent) void {
    while (!ctx.queue_mu.tryLock()) {}
    ctx.pending.append(ctx.allocator, ev) catch {
        ctx.queue_mu.unlock();
        freeQueued(ctx.allocator, ev);
        log.warn("greetd OOM appending event to queue", .{});
        return;
    };
    ctx.queue_mu.unlock();

    seam.shell_schedule_idle(drainCallback, @ptrCast(ctx));
}

// ---------------------------------------------------------------------------
// Drain — runs on GLib main loop, applies events and publishes state.
// ---------------------------------------------------------------------------

fn drainCallback(ctx_ptr: ?*anyopaque) callconv(.c) void {
    drain(@ptrCast(@alignCast(ctx_ptr.?)));
}

fn drain(ctx: *ServiceCtx) void {
    while (!ctx.queue_mu.tryLock()) {}
    const events = ctx.pending.toOwnedSlice(ctx.allocator) catch {
        ctx.queue_mu.unlock();
        return;
    };
    ctx.queue_mu.unlock();

    defer {
        for (events) |ev| freeQueued(ctx.allocator, ev);
        ctx.allocator.free(events);
    }

    for (events) |ev| applyEvent(ctx, ev);
}

fn applyEvent(ctx: *ServiceCtx, ev: QueuedEvent) void {
    var message: ?[]const u8 = null;
    var message_type: ?[]const u8 = null;
    var error_type: ?[]const u8 = null;

    switch (ev) {
        .auth_message => |r| {
            _ = reducer.reduce(&ctx.state, .auth_message);
            message = r.auth_message;
            message_type = r.auth_message_type;
        },
        .success => {
            _ = reducer.reduce(&ctx.state, .success);
        },
        .greetd_error => |r| {
            error_type = r.description;
            _ = reducer.reduce(&ctx.state, .error_received);
            log.warn("greetd error ({s}): {s}", .{ r.error_type, r.description });
        },
        .unknown_response => |s| {
            log.warn("greetd unknown response: {s}", .{s});
            return;
        },
        .socket_closed => {
            _ = reducer.reduce(&ctx.state, .socket_closed);
            log.warn("greetd socket closed", .{});
        },
    }

    publishState(ctx, message, message_type, error_type);
}

fn publishState(
    ctx: *ServiceCtx,
    message: ?[]const u8,
    message_type: ?[]const u8,
    error_type: ?[]const u8,
) void {
    const a = ctx.allocator;
    var obj: std.json.ObjectMap = .empty;
    defer obj.deinit(a);

    const phase_str: []const u8 = switch (ctx.state.phase) {
        .idle => "idle",
        .creating => "creating",
        .prompting => "prompting",
        .responding => "responding",
        .ready => "ready",
        .done => "done",
    };

    obj.put(a, "phase", .{ .string = phase_str }) catch return;

    if (ctx.current_username) |u| {
        obj.put(a, "username", .{ .string = u }) catch return;
    } else {
        obj.put(a, "username", .null) catch return;
    }

    if (message) |m| {
        obj.put(a, "message", .{ .string = m }) catch return;
    } else {
        obj.put(a, "message", .null) catch return;
    }

    if (message_type) |mt| {
        obj.put(a, "messageType", .{ .string = mt }) catch return;
    } else {
        obj.put(a, "messageType", .null) catch return;
    }

    if (error_type) |et| {
        obj.put(a, "errorType", .{ .string = et }) catch return;
    } else {
        obj.put(a, "errorType", .null) catch return;
    }

    ctx.broker.publish("greetd.state", .{ .object = obj }) catch |err|
        log.warn("publish greetd.state: {s}", .{@errorName(err)});
}

// ---------------------------------------------------------------------------
// Command handlers — all run on the GLib main loop.
// ---------------------------------------------------------------------------

fn handleAuthenticate(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    if (ctx.state.phase != .idle) {
        return okReply(allocator, false, "session already in progress");
    }

    const username = switch (payload) {
        .object => |o| blk: {
            const v = o.get("username") orelse return okReply(allocator, false, "missing username");
            break :blk switch (v) {
                .string => |s| s,
                else => return okReply(allocator, false, "username must be a string"),
            };
        },
        else => return okReply(allocator, false, "invalid payload"),
    };

    // Update tracked username.
    if (ctx.current_username) |u| allocator.free(u);
    ctx.current_username = allocator.dupe(u8, username) catch null;

    sendRequest(allocator, ctx.socket_fd, .{ .create_session = .{ .username = username } }) catch |err| {
        log.warn("greetd: create_session write failed: {s}", .{@errorName(err)});
        return okReply(allocator, false, "socket write failed");
    };

    _ = reducer.reduce(&ctx.state, .authenticate);
    publishState(ctx, null, null, null);

    return okReply(allocator, true, null);
}

fn handleRespond(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    if (ctx.state.phase != .prompting) {
        return okReply(allocator, false, "not waiting for a response");
    }

    const response: ?[]const u8 = switch (payload) {
        .object => |o| blk: {
            const v = o.get("response") orelse break :blk null;
            break :blk switch (v) {
                .string => |s| s,
                .null => null,
                else => return okReply(allocator, false, "response must be string or null"),
            };
        },
        else => return okReply(allocator, false, "invalid payload"),
    };

    // NOTE: response value intentionally not logged (security).
    sendRequest(allocator, ctx.socket_fd, .{ .post_auth_message_response = .{ .response = response } }) catch |err| {
        log.warn("greetd: post_auth_message_response write failed: {s}", .{@errorName(err)});
        return okReply(allocator, false, "socket write failed");
    };

    _ = reducer.reduce(&ctx.state, .response_posted);
    publishState(ctx, null, null, null);

    return okReply(allocator, true, null);
}

fn handleStart(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    if (ctx.state.phase != .ready) {
        return okReply(allocator, false, "session not ready to start");
    }

    const obj = switch (payload) {
        .object => |o| o,
        else => return okReply(allocator, false, "invalid payload"),
    };

    const cmd = parseStringArray(allocator, obj.get("cmd")) catch
        return okReply(allocator, false, "cmd must be a non-empty array of strings");
    defer allocator.free(cmd);

    const env = parseStringArray(allocator, obj.get("env")) catch
        return okReply(allocator, false, "env must be an array of strings");
    defer allocator.free(env);

    sendRequest(allocator, ctx.socket_fd, .{ .start_session = .{ .cmd = cmd, .env = env } }) catch |err| {
        log.warn("greetd: start_session write failed: {s}", .{@errorName(err)});
        return okReply(allocator, false, "socket write failed");
    };

    _ = reducer.reduce(&ctx.state, .session_start_sent);
    publishState(ctx, null, null, null);

    return okReply(allocator, true, null);
}

fn handleCancel(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    _ = payload;

    sendRequest(allocator, ctx.socket_fd, .cancel_session) catch |err| {
        log.warn("greetd: cancel_session write failed: {s}", .{@errorName(err)});
    };

    _ = reducer.reduce(&ctx.state, .cancelled);
    publishState(ctx, null, null, null);

    return okReply(allocator, true, null);
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn okReply(allocator: std.mem.Allocator, ok: bool, err_msg: ?[]const u8) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    errdefer obj.deinit(allocator);
    try obj.put(allocator, "ok", .{ .bool = ok });
    if (err_msg) |m| {
        try obj.put(allocator, "error", .{ .string = m });
    } else {
        try obj.put(allocator, "error", .null);
    }
    return .{ .object = obj };
}

fn parseStringArray(allocator: std.mem.Allocator, val: ?std.json.Value) ![][]const u8 {
    const arr = switch (val orelse return error.Missing) {
        .array => |a| a,
        else => return error.NotAnArray,
    };
    const out = try allocator.alloc([]const u8, arr.items.len);
    for (arr.items, 0..) |item, i| {
        out[i] = switch (item) {
            .string => |s| s,
            else => {
                allocator.free(out);
                return error.NotStringItem;
            },
        };
    }
    return out;
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

pub const GreetdService = struct {
    ctx: *ServiceCtx,
    reader_ctx: *ReaderCtx,
    thread: std.Thread,

    /// Start the greetd service. Returns error.NotRunningUnderGreetd when
    /// GREETD_SOCK is not set (i.e. not launched by greetd).
    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !GreetdService {
        if (comptime !builtin.link_libc) return error.NotRunningUnderGreetd;

        const sock_ptr = std.c.getenv("GREETD_SOCK") orelse
            return error.NotRunningUnderGreetd;
        const sock_path = std.mem.span(sock_ptr);

        const fd = try connectUnix(sock_path);
        errdefer std.Io.Threaded.closeFd(fd);

        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .socket_fd = fd,
            .state = .{},
            .current_username = null,
            .queue_mu = .unlocked,
            .pending = .empty,
        };
        errdefer {
            if (ctx.current_username) |u| allocator.free(u);
            for (ctx.pending.items) |ev| freeQueued(allocator, ev);
            ctx.pending.deinit(allocator);
        }

        const reader_ctx = try allocator.create(ReaderCtx);
        errdefer allocator.destroy(reader_ctx);

        reader_ctx.* = .{
            .allocator = allocator,
            .socket_fd = fd,
            .service_ctx = ctx,
            .running = .init(true),
        };

        try broker.registerCommand("greetd.authenticate", .{ .context = ctx, .call = handleAuthenticate });
        try broker.registerCommand("greetd.respond", .{ .context = ctx, .call = handleRespond });
        try broker.registerCommand("greetd.start", .{ .context = ctx, .call = handleStart });
        try broker.registerCommand("greetd.cancel", .{ .context = ctx, .call = handleCancel });

        const thread = try std.Thread.spawn(.{}, readerThread, .{reader_ctx});

        log.info("greetd service started (socket: {s})", .{sock_path});
        return .{ .ctx = ctx, .reader_ctx = reader_ctx, .thread = thread };
    }

    pub fn stop(self: *GreetdService) void {
        self.reader_ctx.running.store(false, .release);
        std.Io.Threaded.closeFd(self.ctx.socket_fd);
        self.thread.join();

        const a = self.ctx.allocator;

        if (self.ctx.current_username) |u| a.free(u);
        for (self.ctx.pending.items) |ev| freeQueued(a, ev);
        self.ctx.pending.deinit(a);

        a.destroy(self.ctx);
        a.destroy(self.reader_ctx);
    }
};
