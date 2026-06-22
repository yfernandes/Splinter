// Auth service (M09-T01): PAM helper via fork-per-attempt.
//
// IPC events:  auth.prompt  { conversationId, promptId, style, message }
//              auth.result  { conversationId, ok, reason }
// IPC commands: auth.begin   { service?, user? }  -> { ok, conversationId?, error? }
//               auth.respond { conversationId, promptId, response? } -> { ok, error? }
//               auth.cancel  { conversationId }  -> { ok }
//
// Each auth.begin forks a fresh child that runs pam_child_run().  The child writes
// prompt/result frames to a pipe; the parent watches the pipe via a GLib IO watch
// (pam_io_watch_add in pam_child.c) and dispatches to zig_auth_on_child_data.
//
// SECURITY NOTES:
//   - Response text is never logged.
//   - Passwords are never put into log output (no debug prints of auth.respond payload).
//   - Conversation IDs are random u64 values formatted as hex strings.

const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const proto = @import("proto.zig");
const reducer = @import("reducer.zig");

const c = @cImport(@cInclude("pam_child.h"));

const log = std.log.scoped(.auth);

// Maximum concurrent conversations (one is almost always enough for a lock screen).
const MAX_CONVERSATIONS = 4;

// fd_t for clarity
const fd_t = std.posix.fd_t;

// ---------------------------------------------------------------------------
// OS wrappers — service.zig links libc (compiled with zig cc).
// ---------------------------------------------------------------------------

fn osPipe(fds: *[2]fd_t) !void {
    if (std.c.pipe(fds) != 0) return error.PipeFailed;
}

fn osFork() !std.c.pid_t {
    const pid = std.c.fork();
    if (pid < 0) return error.ForkFailed;
    return pid;
}

fn osClose(fd: fd_t) void {
    _ = std.c.close(fd);
}

// ---------------------------------------------------------------------------
// Pipe frame I/O (compiled with libc; not in the test binary).
// ---------------------------------------------------------------------------

fn readExact(fd: fd_t, buf: []u8) error{ EndOfFile, ReadError }!void {
    var off: usize = 0;
    while (off < buf.len) {
        const n = std.posix.read(fd, buf[off..]) catch return error.ReadError;
        if (n == 0) return error.EndOfFile;
        off += n;
    }
}

fn writeExact(fd: fd_t, buf: []const u8) error{WriteError}!void {
    var off: usize = 0;
    while (off < buf.len) {
        const rc = std.c.write(fd, buf.ptr + off, buf.len - off);
        if (rc <= 0) return error.WriteError;
        off += @intCast(rc);
    }
}

fn readChildFrame(allocator: std.mem.Allocator, fd: fd_t) !proto.ChildFrame {
    var hdr: [10]u8 = undefined;
    try readExact(fd, hdr[0..1]);
    switch (hdr[0]) {
        @intFromEnum(proto.FrameKind.prompt) => {
            try readExact(fd, hdr[1..10]);
            const style: proto.PromptStyle = switch (hdr[1]) {
                0 => .echo_off,
                1 => .echo_on,
                2 => .error_msg,
                3 => .text_info,
                else => return error.ProtocolError,
            };
            const id = std.mem.readInt(u32, hdr[2..6], .little);
            const msg_len = std.mem.readInt(u32, hdr[6..10], .little);
            if (msg_len > 4096) return error.ProtocolError;
            const message = try allocator.alloc(u8, msg_len);
            errdefer allocator.free(message);
            try readExact(fd, message);
            return .{ .prompt = .{ .style = style, .id = id, .message = message } };
        },
        @intFromEnum(proto.FrameKind.result) => {
            try readExact(fd, hdr[1..10]);
            const ok = hdr[1] != 0;
            const pam_status = std.mem.readInt(i32, hdr[2..6], .little);
            const msg_len = std.mem.readInt(u32, hdr[6..10], .little);
            if (msg_len > 512) return error.ProtocolError;
            const message: ?[]u8 = if (msg_len > 0) blk: {
                const m = try allocator.alloc(u8, msg_len);
                errdefer allocator.free(m);
                try readExact(fd, m);
                break :blk m;
            } else null;
            return .{ .result = .{ .ok = ok, .pam_status = pam_status, .message = message } };
        },
        else => return error.ProtocolError,
    }
}

fn writeResponseFrame(fd: fd_t, resp: proto.ResponseFrame) error{WriteError}!void {
    var buf: [8 + 4096]u8 = undefined;
    const n = proto.encodeResponse(&buf, resp);
    try writeExact(fd, buf[0..n]);
}

fn osWaitpid(pid: std.c.pid_t) void {
    _ = std.c.waitpid(pid, null, 0);
}

fn osKill(pid: std.c.pid_t) void {
    _ = std.c.kill(pid, std.posix.SIG.TERM);
    osWaitpid(pid);
}

fn osSetCloseOnExec(fd: fd_t) !void {
    const F_GETFD: c_int = 1;
    const F_SETFD: c_int = 2;
    const FD_CLOEXEC: c_int = 1;
    const flags = std.c.fcntl(fd, F_GETFD);
    if (flags < 0) return error.FcntlFailed;
    if (std.c.fcntl(fd, F_SETFD, flags | FD_CLOEXEC) < 0) return error.FcntlFailed;
}

// ---------------------------------------------------------------------------
// Conversation entry
// ---------------------------------------------------------------------------

const Conversation = struct {
    id_str: [17]u8, // 16 hex chars + 0-sentinel
    id_num: u64,
    state: reducer.ConversationState,
    child_pid: std.c.pid_t,
    parent_read_fd: fd_t, // parent reads child frames from this
    parent_write_fd: fd_t, // parent writes responses to this
    watch_tag: c_uint,

    fn idSlice(self: *const Conversation) []const u8 {
        return self.id_str[0..16];
    }
};

// ---------------------------------------------------------------------------
// Service context
// ---------------------------------------------------------------------------

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    convs: [MAX_CONVERSATIONS]?Conversation,

    fn findByIdNum(self: *ServiceCtx, id_num: u64) ?*Conversation {
        for (&self.convs) |*slot| {
            if (slot.*) |*conv| {
                if (conv.id_num == id_num) return conv;
            }
        }
        return null;
    }

    fn findByIdStr(self: *ServiceCtx, id_str: []const u8) ?*Conversation {
        for (&self.convs) |*slot| {
            if (slot.*) |*conv| {
                if (std.mem.eql(u8, conv.idSlice(), id_str)) return conv;
            }
        }
        return null;
    }

    fn allocSlot(self: *ServiceCtx) ?*?Conversation {
        for (&self.convs) |*slot| {
            if (slot.* == null) return slot;
        }
        return null;
    }
};

var g_ctx: ?*ServiceCtx = null;

// ---------------------------------------------------------------------------
// Public service API
// ---------------------------------------------------------------------------

pub const AuthService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !AuthService {
        const ctx = try allocator.create(ServiceCtx);
        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .convs = [_]?Conversation{null} ** MAX_CONVERSATIONS,
        };
        g_ctx = ctx;

        try broker.registerCommand("auth.begin", .{ .context = ctx, .call = handleBegin });
        try broker.registerCommand("auth.respond", .{ .context = ctx, .call = handleRespond });
        try broker.registerCommand("auth.cancel", .{ .context = ctx, .call = handleCancel });

        log.info("auth service started", .{});
        return .{ .ctx = ctx };
    }

    pub fn stop(self: *AuthService) void {
        for (&self.ctx.convs) |*slot| {
            if (slot.*) |*conv| {
                dropConversation(conv, true);
                slot.* = null;
            }
        }
        g_ctx = null;
        self.ctx.allocator.destroy(self.ctx);
    }
};

// ---------------------------------------------------------------------------
// Command handlers
// ---------------------------------------------------------------------------

fn handleBegin(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    const service_arg = strField(payload, "service");
    const user_arg = strField(payload, "user");

    const slot = ctx.allocSlot() orelse
        return errReply(allocator, "too many concurrent auth conversations");

    var id_bytes: [8]u8 = undefined;
    _ = std.os.linux.getrandom(&id_bytes, 8, 0);
    const id_num = std.mem.readInt(u64, &id_bytes, .little);
    var id_str: [17]u8 = undefined;
    _ = std.fmt.bufPrint(id_str[0..16], "{x:0>16}", .{id_num}) catch unreachable;
    id_str[16] = 0;

    // Two pipes:
    //   pipe_c2p[0] = parent reads,  pipe_c2p[1] = child writes  (prompts + result)
    //   pipe_p2c[0] = child reads,   pipe_p2c[1] = parent writes (responses)
    var pipe_c2p: [2]fd_t = undefined;
    var pipe_p2c: [2]fd_t = undefined;
    try osPipe(&pipe_c2p);
    errdefer {
        osClose(pipe_c2p[0]);
        osClose(pipe_c2p[1]);
    }
    try osPipe(&pipe_p2c);
    errdefer {
        osClose(pipe_p2c[0]);
        osClose(pipe_p2c[1]);
    }

    // Parent-side fds: set close-on-exec so they don't leak into the child.
    try osSetCloseOnExec(pipe_c2p[0]);
    try osSetCloseOnExec(pipe_p2c[1]);

    const pid = try osFork();

    if (pid == 0) {
        // ---- CHILD ----
        osClose(pipe_c2p[0]);
        osClose(pipe_p2c[1]);

        // Null-terminated service / user strings for C.  Memory doesn't matter —
        // the child exits after pam_child_run returns.
        const svc_z: ?[*:0]const u8 = if (service_arg) |s|
            (ctx.allocator.dupeZ(u8, s) catch null)
        else
            null;
        const usr_z: ?[*:0]const u8 = if (user_arg) |u|
            (ctx.allocator.dupeZ(u8, u) catch null)
        else
            null;

        c.pam_child_run(
            pipe_c2p[1],
            pipe_p2c[0],
            if (svc_z) |s| s else null,
            if (usr_z) |u| u else null,
        );
        unreachable; // pam_child_run calls _exit()
    }

    // ---- PARENT ----
    osClose(pipe_c2p[1]);
    osClose(pipe_p2c[0]);

    const watch_tag = c.pam_io_watch_add(pipe_c2p[0], id_num);
    if (watch_tag == 0) {
        osClose(pipe_c2p[0]);
        osClose(pipe_p2c[1]);
        osKill(pid);
        return errReply(allocator, "failed to register IO watch");
    }

    var conv_state = reducer.ConversationState{ .id = id_str[0..16] };
    _ = reducer.reduce(&conv_state, .begun);

    slot.* = Conversation{
        .id_str = id_str,
        .id_num = id_num,
        .state = conv_state,
        .child_pid = pid,
        .parent_read_fd = pipe_c2p[0],
        .parent_write_fd = pipe_p2c[1],
        .watch_tag = watch_tag,
    };
    // state.id must point into the slot's own id_str for its lifetime.
    slot.*.?.state.id = slot.*.?.id_str[0..16];

    log.info("auth conversation {s} started (pid {})", .{ id_str[0..16], pid });

    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = true });
    try obj.put(allocator, "conversationId", .{ .string = try allocator.dupe(u8, id_str[0..16]) });
    try obj.put(allocator, "error", .null);
    return .{ .object = obj };
}

fn handleRespond(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    const conv_id = strField(payload, "conversationId") orelse
        return errReply(allocator, "missing conversationId");
    const prompt_id: u32 = blk: {
        const v = intField(payload, "promptId") orelse
            return errReply(allocator, "missing promptId");
        break :blk @intCast(v);
    };

    const conv = ctx.findByIdStr(conv_id) orelse
        return errReply(allocator, "unknown conversationId");

    if (conv.state.phase != .waiting_response)
        return errReply(allocator, "not waiting for a response");

    if (conv.state.pending_prompt_id) |expected| {
        if (expected != prompt_id) return errReply(allocator, "wrong promptId");
    }

    const text: ?[]const u8 = strField(payload, "response");
    writeResponseFrame(conv.parent_write_fd, .{ .id = prompt_id, .text = text }) catch |err| {
        log.warn("conv {s}: write response failed: {s}", .{ conv.idSlice(), @errorName(err) });
        return errReply(allocator, "pipe write failed");
    };

    _ = reducer.reduce(&conv.state, .response_sent);

    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = true });
    try obj.put(allocator, "error", .null);
    return .{ .object = obj };
}

fn handleCancel(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    const conv_id = strField(payload, "conversationId") orelse
        return errReply(allocator, "missing conversationId");

    for (&ctx.convs) |*slot| {
        if (slot.*) |*conv| {
            if (std.mem.eql(u8, conv.idSlice(), conv_id)) {
                dropConversation(conv, true);
                slot.* = null;
                var obj: std.json.ObjectMap = .empty;
                try obj.put(allocator, "ok", .{ .bool = true });
                return .{ .object = obj };
            }
        }
    }

    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = false });
    return .{ .object = obj };
}

// ---------------------------------------------------------------------------
// GLib IO watch callback — called on the main-loop thread from C.
// fd == -1 signals pipe HUP (child exited or crashed).
// ---------------------------------------------------------------------------

export fn zig_auth_on_child_data(conversation_id: u64, fd: c_int) void {
    const ctx = g_ctx orelse return;
    const conv = ctx.findByIdNum(conversation_id) orelse return;

    if (fd < 0) {
        if (conv.state.phase != .done) {
            log.warn("conv {s}: child pipe closed without result (crash?)", .{conv.idSlice()});
            _ = reducer.reduce(&conv.state, .child_crashed);
            publishResult(ctx, conv.idSlice(), false, "authentication helper crashed");
        }
        reapConversation(ctx, conv);
        return;
    }

    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const frame = readChildFrame(a, @intCast(fd)) catch |err| {
        log.warn("conv {s}: frame read error: {s}", .{ conv.idSlice(), @errorName(err) });
        _ = reducer.reduce(&conv.state, .child_crashed);
        publishResult(ctx, conv.idSlice(), false, "protocol error");
        reapConversation(ctx, conv);
        return;
    };

    switch (frame) {
        .prompt => |p| {
            _ = reducer.reduce(&conv.state, .{ .prompt_received = p.id });
            const style_str: []const u8 = switch (p.style) {
                .echo_off => "echo_off",
                .echo_on => "echo_on",
                .error_msg => "error_msg",
                .text_info => "text_info",
            };
            var obj: std.json.ObjectMap = .empty;
            obj.put(a, "conversationId", .{ .string = conv.idSlice() }) catch return;
            obj.put(a, "promptId", .{ .integer = @intCast(p.id) }) catch return;
            obj.put(a, "style", .{ .string = style_str }) catch return;
            obj.put(a, "message", .{ .string = p.message }) catch return;
            ctx.broker.publish("auth.prompt", .{ .object = obj }) catch |err|
                log.warn("publish auth.prompt: {s}", .{@errorName(err)});
        },
        .result => |r| {
            _ = reducer.reduce(&conv.state, .{ .result_received = r.ok });
            publishResult(ctx, conv.idSlice(), r.ok, r.message);
            reapConversation(ctx, conv);
        },
    }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn publishResult(ctx: *ServiceCtx, id: []const u8, ok: bool, reason: ?[]const u8) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "conversationId", .{ .string = id }) catch return;
    obj.put(a, "ok", .{ .bool = ok }) catch return;
    obj.put(a, "reason", if (reason) |r| .{ .string = r } else .null) catch return;
    ctx.broker.publish("auth.result", .{ .object = obj }) catch |err|
        log.warn("publish auth.result: {s}", .{@errorName(err)});
}

fn dropConversation(conv: *Conversation, kill: bool) void {
    if (kill) osKill(conv.child_pid);
    osClose(conv.parent_read_fd);
    osClose(conv.parent_write_fd);
    _ = reducer.reduce(&conv.state, .cancelled);
}

fn reapConversation(ctx: *ServiceCtx, conv: *Conversation) void {
    const pid = conv.child_pid;
    osClose(conv.parent_read_fd);
    osClose(conv.parent_write_fd);
    conv.watch_tag = 0;

    for (&ctx.convs) |*slot| {
        if (slot.*) |*s| {
            if (s.id_num == conv.id_num) {
                slot.* = null;
                break;
            }
        }
    }

    osWaitpid(pid);
    log.info("auth child pid {} reaped", .{pid});
}

fn strField(value: std.json.Value, key: []const u8) ?[]const u8 {
    if (value != .object) return null;
    const v = value.object.get(key) orelse return null;
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

fn intField(value: std.json.Value, key: []const u8) ?i64 {
    if (value != .object) return null;
    const v = value.object.get(key) orelse return null;
    return switch (v) {
        .integer => |i| i,
        else => null,
    };
}

fn errReply(allocator: std.mem.Allocator, msg: []const u8) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = false });
    try obj.put(allocator, "conversationId", .null);
    try obj.put(allocator, "error", .{ .string = msg });
    return .{ .object = obj };
}
