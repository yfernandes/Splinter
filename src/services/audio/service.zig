const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const types = @import("types.zig");

const c = @cImport(@cInclude("pipewire.h"));

const log = std.log.scoped(.audio);

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    pw: *c.ShellAudioCtx,
    // Node map: id → AudioNode. Owned; all strings arena-allocated per publish cycle.
    sinks: std.AutoHashMap(u32, types.AudioNode),
    sources: std.AutoHashMap(u32, types.AudioNode),
    streams: std.AutoHashMap(u32, types.AudioNode),
    default_sink: ?[]u8,
    default_source: ?[]u8,
};

pub const AudioService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !AudioService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator    = allocator,
            .broker       = broker,
            .pw           = undefined,
            .sinks        = .init(allocator),
            .sources      = .init(allocator),
            .streams      = .init(allocator),
            .default_sink   = null,
            .default_source = null,
        };
        errdefer deinitCtx(ctx);

        const pw = c.shell_audio_init(onNodeUpdate, onNodeRemoved, onDefaultChanged, ctx)
            orelse return error.PipeWireInitFailed;
        ctx.pw = pw;
        errdefer {
            c.shell_audio_stop(pw);
            c.shell_audio_free(pw);
        }

        try broker.registerCommand("audio.setVolume",  .{ .context = ctx, .call = handleSetVolume });
        try broker.registerCommand("audio.setMute",    .{ .context = ctx, .call = handleSetMute });
        try broker.registerCommand("audio.setDefault", .{ .context = ctx, .call = handleSetDefault });

        if (c.shell_audio_start(pw) != 0) return error.PipeWireStartFailed;

        return .{ .ctx = ctx };
    }

    pub fn stop(self: *AudioService) void {
        c.shell_audio_stop(self.ctx.pw);
        c.shell_audio_free(self.ctx.pw);
        deinitCtx(self.ctx);
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn deinitCtx(ctx: *ServiceCtx) void {
    freeNodeMap(&ctx.sinks);
    freeNodeMap(&ctx.sources);
    freeNodeMap(&ctx.streams);
    if (ctx.default_sink)   |s| ctx.allocator.free(s);
    if (ctx.default_source) |s| ctx.allocator.free(s);
}

fn freeNodeMap(map: *std.AutoHashMap(u32, types.AudioNode)) void {
    var it = map.iterator();
    while (it.next()) |entry| {
        const node = entry.value_ptr;
        map.allocator.free(node.name);
        map.allocator.free(node.nick);
    }
    map.deinit();
}

// ---------------------------------------------------------------------------
// PipeWire callbacks (fire on GLib main loop thread — no extra marshalling)
// ---------------------------------------------------------------------------

fn onNodeUpdate(
    id: u32,
    name_ptr: [*c]const u8,
    nick_ptr: [*c]const u8,
    is_sink: c_int,
    is_stream: c_int,
    linear_vol: f32,
    muted_raw: c_int,
    user: ?*anyopaque,
) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    const allocator = ctx.allocator;

    const name_z: [*:0]const u8 = @ptrCast(name_ptr);
    const nick_z: [*:0]const u8 = @ptrCast(nick_ptr);

    const kind: types.AudioKind = if (is_sink != 0) .sink
        else if (is_stream != 0) .stream
        else .source;

    const map = nodeMap(ctx, kind);

    const volume: f64 = if (linear_vol >= 0.0)
        types.perceptualVolume(linear_vol)
    else if (map.get(id)) |existing| existing.volume
    else 0.0;

    const muted: bool = if (muted_raw >= 0) muted_raw != 0
        else if (map.get(id)) |existing| existing.muted
        else false;

    // If this node already exists, free its old strings before overwriting.
    if (map.getPtr(id)) |existing| {
        allocator.free(existing.name);
        allocator.free(existing.nick);
    }

    const owned_name = allocator.dupe(u8, std.mem.span(name_z)) catch return;
    const owned_nick = allocator.dupe(u8, std.mem.span(nick_z)) catch {
        allocator.free(owned_name);
        return;
    };

    map.put(id, .{
        .id     = id,
        .name   = owned_name,
        .nick   = owned_nick,
        .kind   = kind,
        .volume = volume,
        .muted  = muted,
    }) catch {
        allocator.free(owned_name);
        allocator.free(owned_nick);
        return;
    };

    publishAll(ctx);
}

fn onNodeRemoved(id: u32, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));

    for ([_]*std.AutoHashMap(u32, types.AudioNode){ &ctx.sinks, &ctx.sources, &ctx.streams }) |map| {
        if (map.fetchRemove(id)) |entry| {
            ctx.allocator.free(entry.value.name);
            ctx.allocator.free(entry.value.nick);
            publishAll(ctx);
            return;
        }
    }
}

fn onDefaultChanged(
    sink_ptr: [*c]const u8,
    source_ptr: [*c]const u8,
    user: ?*anyopaque,
) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    const allocator = ctx.allocator;

    if (ctx.default_sink)   |s| allocator.free(s);
    if (ctx.default_source) |s| allocator.free(s);

    ctx.default_sink = if (sink_ptr != null)
        allocator.dupe(u8, std.mem.span(@as([*:0]const u8, @ptrCast(sink_ptr)))) catch null
    else null;

    ctx.default_source = if (source_ptr != null)
        allocator.dupe(u8, std.mem.span(@as([*:0]const u8, @ptrCast(source_ptr)))) catch null
    else null;

    publishDefault(ctx);
}

// ---------------------------------------------------------------------------
// Publishing
// ---------------------------------------------------------------------------

fn nodeMap(ctx: *ServiceCtx, kind: types.AudioKind) *std.AutoHashMap(u32, types.AudioNode) {
    return switch (kind) {
        .sink   => &ctx.sinks,
        .source => &ctx.sources,
        .stream => &ctx.streams,
    };
}

fn publishAll(ctx: *ServiceCtx) void {
    publishNodeList(ctx.allocator, ctx.broker, "audio.sinks",   &ctx.sinks);
    publishNodeList(ctx.allocator, ctx.broker, "audio.sources", &ctx.sources);
    publishDefault(ctx);
}

fn publishNodeList(
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    channel: []const u8,
    map: *std.AutoHashMap(u32, types.AudioNode),
) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr: std.json.Array = .init(a);

    var it = map.iterator();
    while (it.next()) |entry| {
        const node = entry.value_ptr.*;
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "id",     .{ .integer = @intCast(node.id) }) catch return;
        obj.put(a, "name",   .{ .string  = node.name }) catch return;
        obj.put(a, "nick",   .{ .string  = node.nick }) catch return;
        obj.put(a, "volume", .{ .float   = node.volume }) catch return;
        obj.put(a, "muted",  .{ .bool    = node.muted }) catch return;
        arr.append(.{ .object = obj }) catch return;
    }

    var root: std.json.ObjectMap = .empty;
    root.put(a, "nodes", .{ .array = arr }) catch return;

    broker.publish(channel, .{ .object = root }) catch |err|
        log.warn("publish {s}: {s}", .{ channel, @errorName(err) });
}

fn publishDefault(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "sink",   if (ctx.default_sink)   |s| .{ .string = s } else .null) catch return;
    obj.put(a, "source", if (ctx.default_source) |s| .{ .string = s } else .null) catch return;

    ctx.broker.publish("audio.default", .{ .object = obj }) catch |err|
        log.warn("publish audio.default: {s}", .{@errorName(err)});
}

// ---------------------------------------------------------------------------
// Command handlers
// ---------------------------------------------------------------------------

fn handleSetVolume(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    payload: std.json.Value,
) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const id: u32 = @intCast(payload.object.get("id").?.integer);
    const perceptual: f64 = jsonFloat(payload.object.get("volume").?);
    const linear = types.linearVolume(perceptual);

    const ok = (c.shell_audio_set_volume(ctx.pw, id, linear) == 0);
    return okReply(allocator, ok);
}

fn handleSetMute(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    payload: std.json.Value,
) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const id: u32 = @intCast(payload.object.get("id").?.integer);
    const muted: bool = payload.object.get("muted").?.bool;

    const ok = (c.shell_audio_set_mute(ctx.pw, id, if (muted) 1 else 0) == 0);
    return okReply(allocator, ok);
}

fn handleSetDefault(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    payload: std.json.Value,
) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const name_slice = payload.object.get("name").?.string;
    const kind_slice = payload.object.get("kind").?.string;

    const name_z = try allocator.dupeZ(u8, name_slice);
    defer allocator.free(name_z);

    const is_source: c_int = if (std.mem.eql(u8, kind_slice, "source")) 1 else 0;
    const ok = (c.shell_audio_set_default(ctx.pw, name_z.ptr, is_source) == 0);
    return okReply(allocator, ok);
}

fn okReply(allocator: std.mem.Allocator, ok: bool) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    errdefer obj.deinit(allocator);
    try obj.put(allocator, try allocator.dupe(u8, "ok"), .{ .bool = ok });
    return .{ .object = obj };
}

fn jsonFloat(value: std.json.Value) f64 {
    return switch (value) {
        .float   => |v| v,
        .integer => |v| @floatFromInt(v),
        else     => 0.0,
    };
}
