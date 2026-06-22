// Polkit authentication agent service (M09-T02).
//
// IPC events:
//   polkit.request   { requestId, actionId, message, iconName, identities, details }
//   polkit.prompt    { requestId, promptId, echo, message }
//   polkit.info      { requestId, message }
//   polkit.error     { requestId, message }
//   polkit.completed { requestId, ok }
//
// IPC commands:
//   polkit.respond { requestId, promptId, response }  -> { ok, error? }
//   polkit.cancel  { requestId }                      -> { ok }
//
// One PolkitAgentSession runs at a time.  Requests arriving while one is
// active are queued (phase=pending) and started automatically when the
// active session finishes.
//
// SECURITY NOTES:
//   - Response text is never logged.
//   - Response buffers are zeroed on the stack before returning.
//   - Passwords must not appear in any IPC trace output.

const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const polkit_reducer = @import("polkit_reducer.zig");

const c = @cImport(@cInclude("polkit_agent.h"));

const log = std.log.scoped(.polkit);

const MAX_REQUESTS = 8;
// Maximum cookie length.  Polkit cookies are UUIDs + extra data; 512 is generous.
const MAX_COOKIE = 512;
// Maximum identity string length.
const MAX_IDENTITY = 512;

// ---------------------------------------------------------------------------
// Per-request slot
// ---------------------------------------------------------------------------

const Request = struct {
    // Null-terminated cookie buffer (also the requestId on the IPC bus).
    cookie_buf: [MAX_COOKIE + 1]u8,
    cookie_len: usize,
    // First identity string (chosen automatically; polkit_identity_to_string format).
    identity_buf: [MAX_IDENTITY + 1]u8,
    identity_len: usize,
    state: polkit_reducer.State,

    fn cookieSlice(self: *const Request) []const u8 {
        return self.cookie_buf[0..self.cookie_len];
    }

    fn cookieZ(self: *const Request) [*:0]const u8 {
        return self.cookie_buf[0..self.cookie_len :0];
    }

    fn identityZ(self: *const Request) [*:0]const u8 {
        return self.identity_buf[0..self.identity_len :0];
    }
};

// ---------------------------------------------------------------------------
// Service context
// ---------------------------------------------------------------------------

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    slots: [MAX_REQUESTS]?Request,

    fn findByCookie(self: *ServiceCtx, cookie: []const u8) ?*Request {
        for (&self.slots) |*slot| {
            if (slot.*) |*req| {
                if (std.mem.eql(u8, req.cookieSlice(), cookie)) return req;
            }
        }
        return null;
    }

    fn allocSlot(self: *ServiceCtx) ?*?Request {
        for (&self.slots) |*slot| {
            if (slot.* == null) return slot;
        }
        return null;
    }

    fn countActive(self: *ServiceCtx) usize {
        var n: usize = 0;
        for (&self.slots) |*slot| {
            if (slot.*) |*req| {
                if (req.state.phase == .active or req.state.phase == .prompting) n += 1;
            }
        }
        return n;
    }

    // Try to advance the first pending request to active by starting its session.
    fn tryStartNext(self: *ServiceCtx) void {
        if (self.countActive() > 0) return;
        for (&self.slots) |*slot| {
            if (slot.*) |*req| {
                if (req.state.phase != .pending) continue;
                _ = polkit_reducer.reduce(&req.state, .session_started);
                const ok = c.polkit_agent_start_session(req.cookieZ(), req.identityZ());
                if (!ok) {
                    log.warn("polkit: failed to start session for {s}", .{req.cookieSlice()});
                    publishCompleted(self, req.cookieSlice(), false);
                    _ = polkit_reducer.reduce(&req.state, .{ .completed = false });
                    slot.* = null;
                }
                return;
            }
        }
    }
};

var g_ctx: ?*ServiceCtx = null;

// ---------------------------------------------------------------------------
// Public service API
// ---------------------------------------------------------------------------

pub const PolkitService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !PolkitService {
        const ctx = try allocator.create(ServiceCtx);
        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .slots = [_]?Request{null} ** MAX_REQUESTS,
        };
        g_ctx = ctx;

        try broker.registerCommand("polkit.respond", .{ .context = ctx, .call = handleRespond });
        try broker.registerCommand("polkit.cancel", .{ .context = ctx, .call = handleCancel });

        if (!c.polkit_agent_init()) {
            log.warn("polkit agent registration failed (no polkitd running?)", .{});
            // Not fatal — the service still handles IPC if polkitd appears later.
        }

        log.info("polkit service started", .{});
        return .{ .ctx = ctx };
    }

    pub fn stop(self: *PolkitService) void {
        c.polkit_agent_teardown();
        g_ctx = null;
        self.ctx.allocator.destroy(self.ctx);
    }
};

// ---------------------------------------------------------------------------
// Command handlers
// ---------------------------------------------------------------------------

fn handleRespond(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    const req_id = strField(payload, "requestId") orelse
        return errReply(allocator, "missing requestId");
    const prompt_id: u32 = blk: {
        const v = intField(payload, "promptId") orelse
            return errReply(allocator, "missing promptId");
        break :blk @intCast(v);
    };

    const req = ctx.findByCookie(req_id) orelse
        return errReply(allocator, "unknown requestId");

    if (req.state.phase != .prompting)
        return errReply(allocator, "not waiting for a response");

    if (req.state.pending_prompt_id) |expected| {
        if (expected != prompt_id)
            return errReply(allocator, "wrong promptId");
    }

    // Copy the response into a zeroed stack buffer; feed to C; zero it immediately.
    const text = strField(payload, "response") orelse "";
    var resp_buf: [4096]u8 = undefined;
    if (text.len > resp_buf.len - 1) return errReply(allocator, "response too long");
    @memcpy(resp_buf[0..text.len], text);
    resp_buf[text.len] = 0;
    c.polkit_agent_session_feed(req.cookieZ(), &resp_buf);
    // Zero before the stack frame is released — secret must not linger.
    @memset(resp_buf[0 .. text.len + 1], 0);

    _ = polkit_reducer.reduce(&req.state, .response_sent);

    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = true });
    try obj.put(allocator, "error", .null);
    return .{ .object = obj };
}

fn handleCancel(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    const req_id = strField(payload, "requestId") orelse
        return errReply(allocator, "missing requestId");

    for (&ctx.slots) |*slot| {
        if (slot.*) |*req| {
            if (!std.mem.eql(u8, req.cookieSlice(), req_id)) continue;

            if (req.state.phase == .active or req.state.phase == .prompting) {
                c.polkit_agent_cancel_request(req.cookieZ());
            }
            _ = polkit_reducer.reduce(&req.state, .cancelled);
            slot.* = null;

            ctx.tryStartNext();

            var obj: std.json.ObjectMap = .empty;
            try obj.put(allocator, "ok", .{ .bool = true });
            return .{ .object = obj };
        }
    }

    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = false });
    return .{ .object = obj };
}

// ---------------------------------------------------------------------------
// C → Zig callbacks (called on the GLib main-loop thread).
// ---------------------------------------------------------------------------

// A new auth request arrived from polkitd.
export fn zig_polkit_on_request(
    cookie_ptr: [*:0]const u8,
    action_id_ptr: [*:0]const u8,
    message_ptr: [*:0]const u8,
    icon_name_ptr: [*:0]const u8,
    identities_ptr: [*:0]const u8,
    details_kv_ptr: [*:0]const u8,
) void {
    const ctx = g_ctx orelse return;

    const cookie = std.mem.span(cookie_ptr);
    const action_id = std.mem.span(action_id_ptr);
    const message = std.mem.span(message_ptr);
    const icon_name = std.mem.span(icon_name_ptr);
    const identities_nl = std.mem.span(identities_ptr);
    const details_kv = std.mem.span(details_kv_ptr);

    if (cookie.len > MAX_COOKIE) {
        log.warn("polkit: cookie too long ({} bytes), dropping request", .{cookie.len});
        return;
    }

    const slot = ctx.allocSlot() orelse {
        log.warn("polkit: request queue full, dropping cookie {s}", .{cookie});
        return;
    };

    // Find the first identity string (split on '\n').
    const first_nl = std.mem.indexOfScalar(u8, identities_nl, '\n') orelse identities_nl.len;
    const first_identity = identities_nl[0..first_nl];

    if (first_identity.len > MAX_IDENTITY) {
        log.warn("polkit: identity string too long, dropping request", .{});
        return;
    }

    var req: Request = undefined;
    @memcpy(req.cookie_buf[0..cookie.len], cookie);
    req.cookie_buf[cookie.len] = 0;
    req.cookie_len = cookie.len;
    @memcpy(req.identity_buf[0..first_identity.len], first_identity);
    req.identity_buf[first_identity.len] = 0;
    req.identity_len = first_identity.len;
    req.state = .{ .cookie = req.cookie_buf[0..cookie.len] };

    slot.* = req;
    const stored = &slot.*.?;

    // Fix up the state's cookie slice to point into the slot's buffer.
    stored.state.cookie = stored.cookie_buf[0..cookie.len];

    log.info("polkit: request {s} action={s}", .{ cookie, action_id });

    // Publish polkit.request to the UI so it can show a dialog skeleton.
    publishRequest(ctx, stored, action_id, message, icon_name, identities_nl, details_kv);

    // Start immediately if nothing is active, otherwise the slot stays pending.
    ctx.tryStartNext();
}

// Session emitted "request" — user input needed.
export fn zig_polkit_on_session_request(
    cookie_ptr: [*:0]const u8,
    prompt_id: u32,
    text_ptr: [*:0]const u8,
    echo: bool,
) void {
    const ctx = g_ctx orelse return;
    const cookie = std.mem.span(cookie_ptr);
    const req = ctx.findByCookie(cookie) orelse return;

    _ = polkit_reducer.reduce(&req.state, .{ .prompt_received = prompt_id });

    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "requestId", .{ .string = cookie }) catch return;
    obj.put(a, "promptId", .{ .integer = @intCast(prompt_id) }) catch return;
    obj.put(a, "echo", .{ .bool = echo }) catch return;
    obj.put(a, "message", .{ .string = std.mem.span(text_ptr) }) catch return;
    ctx.broker.publish("polkit.prompt", .{ .object = obj }) catch |err|
        log.warn("publish polkit.prompt: {s}", .{@errorName(err)});
}

// Session emitted "show-info".
export fn zig_polkit_on_session_info(cookie_ptr: [*:0]const u8, text_ptr: [*:0]const u8) void {
    const ctx = g_ctx orelse return;
    const cookie = std.mem.span(cookie_ptr);

    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "requestId", .{ .string = cookie }) catch return;
    obj.put(a, "message", .{ .string = std.mem.span(text_ptr) }) catch return;
    ctx.broker.publish("polkit.info", .{ .object = obj }) catch |err|
        log.warn("publish polkit.info: {s}", .{@errorName(err)});
}

// Session emitted "show-error".
export fn zig_polkit_on_session_error(cookie_ptr: [*:0]const u8, text_ptr: [*:0]const u8) void {
    const ctx = g_ctx orelse return;
    const cookie = std.mem.span(cookie_ptr);

    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "requestId", .{ .string = cookie }) catch return;
    obj.put(a, "message", .{ .string = std.mem.span(text_ptr) }) catch return;
    ctx.broker.publish("polkit.error", .{ .object = obj }) catch |err|
        log.warn("publish polkit.error: {s}", .{@errorName(err)});
}

// Session emitted "completed".
export fn zig_polkit_on_session_completed(cookie_ptr: [*:0]const u8, gained: bool) void {
    const ctx = g_ctx orelse return;
    const cookie = std.mem.span(cookie_ptr);

    for (&ctx.slots) |*slot| {
        if (slot.*) |*req| {
            if (!std.mem.eql(u8, req.cookieSlice(), cookie)) continue;

            _ = polkit_reducer.reduce(&req.state, .{ .completed = gained });
            publishCompleted(ctx, cookie, gained);
            log.info("polkit: request {s} completed ok={}", .{ cookie, gained });
            slot.* = null;

            ctx.tryStartNext();
            return;
        }
    }
}

// The polkit daemon cancelled the request (GCancellable fired on the C side).
export fn zig_polkit_on_request_cancelled(cookie_ptr: [*:0]const u8) void {
    const ctx = g_ctx orelse return;
    const cookie = std.mem.span(cookie_ptr);

    for (&ctx.slots) |*slot| {
        if (slot.*) |*req| {
            if (!std.mem.eql(u8, req.cookieSlice(), cookie)) continue;

            _ = polkit_reducer.reduce(&req.state, .cancelled);
            publishCompleted(ctx, cookie, false);
            log.info("polkit: request {s} cancelled by daemon", .{cookie});
            slot.* = null;

            ctx.tryStartNext();
            return;
        }
    }
}

// ---------------------------------------------------------------------------
// Publish helpers
// ---------------------------------------------------------------------------

fn publishRequest(
    ctx: *ServiceCtx,
    req: *const Request,
    action_id: []const u8,
    message: []const u8,
    icon_name: []const u8,
    identities_nl: []const u8,
    details_kv: []const u8,
) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Build identities JSON array from '\n'-separated string.
    var ids: std.json.Array = .init(a);
    var it = std.mem.splitScalar(u8, identities_nl, '\n');
    while (it.next()) |id| {
        if (id.len > 0) ids.append(.{ .string = id }) catch return;
    }

    // Build details JSON object from '\n'-separated "key=value" pairs.
    var det: std.json.ObjectMap = .empty;
    var kv_it = std.mem.splitScalar(u8, details_kv, '\n');
    while (kv_it.next()) |pair| {
        if (pair.len == 0) continue;
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        const k = pair[0..eq];
        const v = pair[eq + 1 ..];
        det.put(a, k, .{ .string = v }) catch return;
    }

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "requestId", .{ .string = req.cookieSlice() }) catch return;
    obj.put(a, "actionId", .{ .string = action_id }) catch return;
    obj.put(a, "message", .{ .string = message }) catch return;
    obj.put(a, "iconName", if (icon_name.len > 0) .{ .string = icon_name } else .null) catch return;
    obj.put(a, "identities", .{ .array = ids }) catch return;
    obj.put(a, "details", .{ .object = det }) catch return;

    ctx.broker.publish("polkit.request", .{ .object = obj }) catch |err|
        log.warn("publish polkit.request: {s}", .{@errorName(err)});
}

fn publishCompleted(ctx: *ServiceCtx, cookie: []const u8, ok: bool) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "requestId", .{ .string = cookie }) catch return;
    obj.put(a, "ok", .{ .bool = ok }) catch return;
    ctx.broker.publish("polkit.completed", .{ .object = obj }) catch |err|
        log.warn("publish polkit.completed: {s}", .{@errorName(err)});
}

// ---------------------------------------------------------------------------
// Payload helpers
// ---------------------------------------------------------------------------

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
    try obj.put(allocator, "error", .{ .string = msg });
    return .{ .object = obj };
}
