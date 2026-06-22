const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const dbus = @import("../dbus/dbus.zig");
const types = @import("types.zig");

const seam = @cImport(@cInclude("shell.h"));

const log = std.log.scoped(.mpris);

const MPRIS_PREFIX = "org.mpris.MediaPlayer2.";
const MPRIS_PATH = "/org/mpris/MediaPlayer2";
const MPRIS_PLAYER_IFACE = "org.mpris.MediaPlayer2.Player";
const DBUS_DEST = "org.freedesktop.DBus";
const DBUS_PATH = "/org/freedesktop/DBus";
const DBUS_IFACE = "org.freedesktop.DBus";

const POSITION_POLL_MS: c_uint = 1000;

// Fixed-capacity pool for player entries.  Avoids ArrayList(*PlayerEntry)
// which triggers a comptime circular-type issue via the PlayerEntry→ServiceCtx
// back-pointer.  Stable addresses are required for D-Bus callback user-data.
const MAX_PLAYERS = 16;

// Per-player state.  Each slot lives inside ServiceCtx so its address is stable
// for the service lifetime — safe to hand as a D-Bus callback user-data pointer.
const PlayerEntry = struct {
    // Back-reference to the owning service (stable pointer).
    service: *ServiceCtx,
    bus_name: [:0]u8,
    status: types.PlaybackStatus,
    title: ?[]u8,
    artist: ?[]u8,
    album: ?[]u8,
    art_url: ?[]u8,
    length_us: ?i64,
    position_us: i64,
    props_sub: dbus.SubId,
    seeked_sub: dbus.SubId,

    fn clearFields(self: *PlayerEntry, a: std.mem.Allocator) void {
        if (self.title)   |v| { a.free(v); self.title   = null; }
        if (self.artist)  |v| { a.free(v); self.artist  = null; }
        if (self.album)   |v| { a.free(v); self.album   = null; }
        if (self.art_url) |v| { a.free(v); self.art_url = null; }
        self.length_us = null;
    }
};

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    session: dbus.Conn,
    slots: [MAX_PLAYERS]PlayerEntry,
    slot_count: u8,
    active_bus_name: ?[:0]u8,
    name_owner_sub: dbus.SubId,
    timer_id: u32,
};

pub const MprisService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !MprisService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .session = try dbus.Conn.connect(allocator, .session),
            .slots = undefined,
            .slot_count = 0,
            .active_bus_name = null,
            .name_owner_sub = 0,
            .timer_id = 0,
        };
        errdefer ctx.session.deinit();

        try broker.registerCommand("media.playpause", .{ .context = ctx, .call = handlePlayPause });
        try broker.registerCommand("media.next",      .{ .context = ctx, .call = handleNext });
        try broker.registerCommand("media.previous",  .{ .context = ctx, .call = handlePrevious });
        try broker.registerCommand("media.seek",      .{ .context = ctx, .call = handleSeek });
        try broker.registerCommand("media.setActive", .{ .context = ctx, .call = handleSetActive });

        ctx.name_owner_sub = ctx.session.signalSubscribe(
            DBUS_DEST, DBUS_IFACE, "NameOwnerChanged", DBUS_PATH,
            onNameOwnerChanged, ctx,
        );

        discoverExistingPlayers(ctx) catch |err|
            log.warn("discover existing players: {s}", .{@errorName(err)});

        publishPlayers(ctx);
        publishActive(ctx);

        return .{ .ctx = ctx };
    }

    pub fn stop(self: *MprisService) void {
        const ctx = self.ctx;

        if (ctx.timer_id != 0) {
            seam.shell_timer_remove(ctx.timer_id);
            ctx.timer_id = 0;
        }

        if (ctx.name_owner_sub != 0) ctx.session.signalUnsubscribe(ctx.name_owner_sub);

        for (liveSlices(ctx)) |*entry| {
            freeEntry(ctx, entry);
        }

        if (ctx.active_bus_name) |n| ctx.allocator.free(n);

        ctx.session.deinit();
        ctx.allocator.destroy(ctx);
    }
};

// ---------------------------------------------------------------------------
// Slot helpers
// ---------------------------------------------------------------------------

fn liveSlices(ctx: *ServiceCtx) []PlayerEntry {
    return ctx.slots[0..ctx.slot_count];
}

fn findPlayer(ctx: *ServiceCtx, bus_name: []const u8) ?*PlayerEntry {
    for (liveSlices(ctx)) |*entry| {
        if (std.mem.eql(u8, entry.bus_name, bus_name)) return entry;
    }
    return null;
}

fn allocSlot(ctx: *ServiceCtx) ?*PlayerEntry {
    if (ctx.slot_count >= MAX_PLAYERS) return null;
    const idx = ctx.slot_count;
    ctx.slot_count += 1;
    return &ctx.slots[idx];
}

fn freeEntry(ctx: *ServiceCtx, entry: *PlayerEntry) void {
    if (entry.props_sub != 0) ctx.session.signalUnsubscribe(entry.props_sub);
    if (entry.seeked_sub != 0) ctx.session.signalUnsubscribe(entry.seeked_sub);
    const a = ctx.allocator;
    a.free(entry.bus_name);
    entry.clearFields(a);
}

fn removeEntry(ctx: *ServiceCtx, entry: *PlayerEntry) void {
    freeEntry(ctx, entry);
    // Compact the slot array by moving the last live slot into this slot's position.
    const idx: usize = (@intFromPtr(entry) - @intFromPtr(&ctx.slots[0])) / @sizeOf(PlayerEntry);
    const last = ctx.slot_count - 1;
    if (idx < last) {
        ctx.slots[idx] = ctx.slots[last];
        // If the moved entry's subscriptions had a user-data pointer to the old
        // address, we need to resubscribe.  The existing sub IDs remain valid;
        // only the user-data pointer stored internally by GIO changes.
        // Re-subscribe to update the user-data pointer.
        const moved = &ctx.slots[idx];
        if (moved.props_sub != 0) {
            ctx.session.signalUnsubscribe(moved.props_sub);
            moved.props_sub = ctx.session.subscribePropertiesChanged(
                moved.bus_name.ptr, MPRIS_PATH, onPropertiesChanged, moved,
            );
        }
        if (moved.seeked_sub != 0) {
            ctx.session.signalUnsubscribe(moved.seeked_sub);
            moved.seeked_sub = ctx.session.signalSubscribe(
                moved.bus_name.ptr, MPRIS_PLAYER_IFACE, "Seeked", MPRIS_PATH, onSeeked, moved,
            );
        }
    }
    ctx.slot_count -= 1;
}

// ---------------------------------------------------------------------------
// Player lifecycle
// ---------------------------------------------------------------------------

fn discoverExistingPlayers(ctx: *ServiceCtx) !void {
    const reply = try ctx.session.callSync(
        DBUS_DEST, DBUS_PATH, DBUS_IFACE, "ListNames",
        null, null, "(as)",
    );
    defer ctx.session.freeReply(reply);

    const names_text = try dbus.variant.tupleGet(ctx.allocator, reply, 0);
    defer ctx.allocator.free(names_text);

    var dc: DiscoverCtx = .{ .service = ctx };
    try dbus.variant.arrayIter(names_text.ptr, discoverCallback, &dc);
}

const DiscoverCtx = struct { service: *ServiceCtx };

fn discoverCallback(elem_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const dc: *DiscoverCtx = @ptrCast(@alignCast(user.?));
    const name = dbus.variant.getString(dc.service.allocator, cStr(elem_text)) catch return;
    defer dc.service.allocator.free(name);
    if (std.mem.startsWith(u8, name, MPRIS_PREFIX)) {
        addPlayer(dc.service, name) catch |err|
            log.warn("add initial player {s}: {s}", .{ name, @errorName(err) });
    }
}

fn addPlayer(ctx: *ServiceCtx, bus_name: []const u8) !void {
    if (findPlayer(ctx, bus_name) != null) return;

    const entry = allocSlot(ctx) orelse {
        log.warn("too many MPRIS players; ignoring {s}", .{bus_name});
        return;
    };
    const bus_name_z = try ctx.allocator.dupeZ(u8, bus_name);

    entry.* = .{
        .service = ctx,
        .bus_name = bus_name_z,
        .status = .stopped,
        .title = null,
        .artist = null,
        .album = null,
        .art_url = null,
        .length_us = null,
        .position_us = 0,
        .props_sub = 0,
        .seeked_sub = 0,
    };

    entry.props_sub = ctx.session.subscribePropertiesChanged(
        bus_name_z.ptr, MPRIS_PATH, onPropertiesChanged, entry,
    );
    entry.seeked_sub = ctx.session.signalSubscribe(
        bus_name_z.ptr, MPRIS_PLAYER_IFACE, "Seeked", MPRIS_PATH, onSeeked, entry,
    );

    readPlayerProperties(entry) catch |err|
        log.warn("read initial props for {s}: {s}", .{ bus_name, @errorName(err) });

    if (ctx.active_bus_name == null) {
        if (entry.status == .playing or ctx.slot_count == 1) {
            setActiveByBusName(ctx, bus_name) catch {};
        }
    }

    maybeStartTimer(ctx);
    publishPlayers(ctx);
    publishActive(ctx);
}

fn removePlayer(ctx: *ServiceCtx, bus_name: []const u8) void {
    const entry = findPlayer(ctx, bus_name) orelse return;

    if (ctx.active_bus_name) |active| {
        if (std.mem.eql(u8, active, bus_name)) {
            ctx.allocator.free(active);
            ctx.active_bus_name = null;
        }
    }

    removeEntry(ctx, entry);

    if (ctx.active_bus_name == null and ctx.slot_count > 0) {
        chooseActivePlayer(ctx);
    }

    if (ctx.timer_id != 0 and !anyPlaying(ctx)) {
        seam.shell_timer_remove(ctx.timer_id);
        ctx.timer_id = 0;
    }

    publishPlayers(ctx);
    publishActive(ctx);
}

// ---------------------------------------------------------------------------
// Active player management
// ---------------------------------------------------------------------------

fn chooseActivePlayer(ctx: *ServiceCtx) void {
    for (liveSlices(ctx)) |*entry| {
        if (entry.status == .playing) {
            setActiveByBusName(ctx, entry.bus_name) catch {};
            return;
        }
    }
    if (ctx.slot_count > 0) {
        setActiveByBusName(ctx, ctx.slots[0].bus_name) catch {};
    }
}

fn setActiveByBusName(ctx: *ServiceCtx, bus_name: []const u8) !void {
    if (ctx.active_bus_name) |old| {
        if (std.mem.eql(u8, old, bus_name)) return;
        ctx.allocator.free(old);
        ctx.active_bus_name = null;
    }
    ctx.active_bus_name = try ctx.allocator.dupeZ(u8, bus_name);
}

// ---------------------------------------------------------------------------
// Position polling
// ---------------------------------------------------------------------------

fn anyPlaying(ctx: *ServiceCtx) bool {
    for (liveSlices(ctx)) |*entry| {
        if (entry.status == .playing) return true;
    }
    return false;
}

fn maybeStartTimer(ctx: *ServiceCtx) void {
    if (ctx.timer_id != 0 or !anyPlaying(ctx)) return;
    ctx.timer_id = seam.shell_timer_add(POSITION_POLL_MS, onPositionTick, ctx);
    if (ctx.timer_id == 0) log.warn("failed to create position poll timer", .{});
}

fn onPositionTick(user: ?*anyopaque) callconv(.c) c_int {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    if (!anyPlaying(ctx)) {
        ctx.timer_id = 0;
        return 0; // G_SOURCE_REMOVE
    }
    for (liveSlices(ctx)) |*entry| {
        if (entry.status != .playing) continue;
        const prop = ctx.session.getProperty(
            entry.bus_name.ptr, MPRIS_PATH, MPRIS_PLAYER_IFACE, "Position",
        ) catch continue;
        defer ctx.session.freeReply(prop);
        entry.position_us = parseI64ish(prop) catch continue;
    }
    publishPlayers(ctx);
    return 1; // G_SOURCE_CONTINUE
}

// ---------------------------------------------------------------------------
// Property parsing
// ---------------------------------------------------------------------------

fn readPlayerProperties(entry: *PlayerEntry) !void {
    const props = try entry.service.session.getAllProperties(
        entry.bus_name.ptr, MPRIS_PATH, MPRIS_PLAYER_IFACE,
    );
    defer entry.service.session.freeReply(props);
    try dbus.variant.dictIter(props, parsePlayerProperty, entry);
}

fn parsePlayerProperty(key: [*c]const u8, value_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const entry: *PlayerEntry = @ptrCast(@alignCast(user.?));
    const name = std.mem.span(cStr(key));
    const value = cStr(value_text);
    const a = entry.service.allocator;

    if (std.mem.eql(u8, name, "PlaybackStatus")) {
        const s = dbus.variant.getString(a, value) catch return;
        defer a.free(s);
        entry.status = types.PlaybackStatus.fromString(s);
    } else if (std.mem.eql(u8, name, "Metadata")) {
        entry.clearFields(a);
        dbus.variant.dictIter(value, parseMetadataProperty, entry) catch |err|
            log.warn("parse metadata for {s}: {s}", .{ entry.bus_name, @errorName(err) });
    } else if (std.mem.eql(u8, name, "Position")) {
        entry.position_us = parseI64ish(value) catch 0;
    }
}

fn parseMetadataProperty(key: [*c]const u8, value_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const entry: *PlayerEntry = @ptrCast(@alignCast(user.?));
    const name = std.mem.span(cStr(key));
    const value = cStr(value_text);
    const a = entry.service.allocator;

    if (std.mem.eql(u8, name, "xesam:title")) {
        if (entry.title) |v| a.free(v);
        entry.title = dbus.variant.getString(a, value) catch null;
    } else if (std.mem.eql(u8, name, "xesam:artist")) {
        if (entry.artist) |v| a.free(v);
        entry.artist = null;
        var fc: FirstStringCtx = .{ .allocator = a, .result = &entry.artist };
        dbus.variant.arrayIter(value, getFirstString, &fc) catch {};
    } else if (std.mem.eql(u8, name, "xesam:album")) {
        if (entry.album) |v| a.free(v);
        entry.album = dbus.variant.getString(a, value) catch null;
    } else if (std.mem.eql(u8, name, "mpris:artUrl")) {
        if (entry.art_url) |v| a.free(v);
        entry.art_url = dbus.variant.getString(a, value) catch null;
    } else if (std.mem.eql(u8, name, "mpris:length")) {
        if (parseI64ish(value)) |v| entry.length_us = v else |_| {}
    }
}

const FirstStringCtx = struct {
    allocator: std.mem.Allocator,
    result: *?[]u8,
    found: bool = false,
};

fn getFirstString(elem_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const fc: *FirstStringCtx = @ptrCast(@alignCast(user.?));
    if (fc.found) return;
    fc.result.* = dbus.variant.getString(fc.allocator, cStr(elem_text)) catch null;
    fc.found = true;
}

fn parseI64ish(text: [*:0]const u8) !i64 {
    return dbus.variant.getI64(text) catch {
        const u = try dbus.variant.getU64(text);
        return @intCast(@min(u, @as(u64, @intCast(std.math.maxInt(i64)))));
    };
}

// ---------------------------------------------------------------------------
// D-Bus signal callbacks
// ---------------------------------------------------------------------------

fn onNameOwnerChanged(
    sender: [*c]const u8,
    object_path: [*c]const u8,
    interface_name: [*c]const u8,
    signal_name: [*c]const u8,
    body_text: [*c]const u8,
    user: ?*anyopaque,
) callconv(.c) void {
    _ = sender; _ = object_path; _ = interface_name; _ = signal_name;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    const a = ctx.allocator;
    const body = cStr(body_text);

    const name_raw = dbus.variant.tupleGet(a, body, 0) catch return;
    defer a.free(name_raw);
    const name = dbus.variant.getString(a, name_raw.ptr) catch return;
    defer a.free(name);

    if (!std.mem.startsWith(u8, name, MPRIS_PREFIX)) return;

    const new_owner_raw = dbus.variant.tupleGet(a, body, 2) catch return;
    defer a.free(new_owner_raw);
    const new_owner = dbus.variant.getString(a, new_owner_raw.ptr) catch return;
    defer a.free(new_owner);

    if (new_owner.len == 0) {
        removePlayer(ctx, name);
    } else if (findPlayer(ctx, name) == null) {
        addPlayer(ctx, name) catch |err|
            log.warn("add player {s}: {s}", .{ name, @errorName(err) });
    }
}

fn onPropertiesChanged(
    sender: [*c]const u8,
    object_path: [*c]const u8,
    interface_name: [*c]const u8,
    signal_name: [*c]const u8,
    body_text: [*c]const u8,
    user: ?*anyopaque,
) callconv(.c) void {
    _ = sender; _ = object_path; _ = interface_name; _ = signal_name;
    const entry: *PlayerEntry = @ptrCast(@alignCast(user.?));
    const ctx = entry.service;

    var changed = dbus.variant.parsePropertiesChanged(ctx.allocator, cStr(body_text)) catch return;
    defer changed.deinit(ctx.allocator);

    if (!std.mem.eql(u8, changed.interface_name, MPRIS_PLAYER_IFACE)) return;

    const was_playing = entry.status == .playing;
    dbus.variant.dictIter(changed.changed_text.ptr, parsePlayerProperty, entry) catch {};

    const now_playing = entry.status == .playing;
    if (!was_playing and now_playing and ctx.active_bus_name == null) {
        setActiveByBusName(ctx, entry.bus_name) catch {};
    }
    if (now_playing != was_playing) maybeStartTimer(ctx);

    publishPlayers(ctx);
    publishActive(ctx);
}

fn onSeeked(
    sender: [*c]const u8,
    object_path: [*c]const u8,
    interface_name: [*c]const u8,
    signal_name: [*c]const u8,
    body_text: [*c]const u8,
    user: ?*anyopaque,
) callconv(.c) void {
    _ = sender; _ = object_path; _ = interface_name; _ = signal_name;
    const entry: *PlayerEntry = @ptrCast(@alignCast(user.?));
    const ctx = entry.service;
    const a = ctx.allocator;

    const pos_raw = dbus.variant.tupleGet(a, cStr(body_text), 0) catch return;
    defer a.free(pos_raw);
    entry.position_us = parseI64ish(pos_raw.ptr) catch return;

    publishPlayers(ctx);
}

// ---------------------------------------------------------------------------
// Command handlers
// ---------------------------------------------------------------------------

fn resolvePlayer(ctx: *ServiceCtx, payload: std.json.Value) ?*PlayerEntry {
    if (payload.object.get("bus_name")) |v| {
        if (v == .string) return findPlayer(ctx, v.string);
    }
    if (ctx.active_bus_name) |active| return findPlayer(ctx, active);
    return null;
}

fn handlePlayPause(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = allocator;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const entry = resolvePlayer(ctx, payload) orelse return simpleReply(ctx.allocator, false);
    const reply = ctx.session.callSync(
        entry.bus_name.ptr, MPRIS_PATH, MPRIS_PLAYER_IFACE, "PlayPause",
        null, null, "()",
    ) catch return simpleReply(ctx.allocator, false);
    ctx.session.freeReply(reply);
    return simpleReply(ctx.allocator, true);
}

fn handleNext(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = allocator;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const entry = resolvePlayer(ctx, payload) orelse return simpleReply(ctx.allocator, false);
    const reply = ctx.session.callSync(
        entry.bus_name.ptr, MPRIS_PATH, MPRIS_PLAYER_IFACE, "Next",
        null, null, "()",
    ) catch return simpleReply(ctx.allocator, false);
    ctx.session.freeReply(reply);
    return simpleReply(ctx.allocator, true);
}

fn handlePrevious(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = allocator;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const entry = resolvePlayer(ctx, payload) orelse return simpleReply(ctx.allocator, false);
    const reply = ctx.session.callSync(
        entry.bus_name.ptr, MPRIS_PATH, MPRIS_PLAYER_IFACE, "Previous",
        null, null, "()",
    ) catch return simpleReply(ctx.allocator, false);
    ctx.session.freeReply(reply);
    return simpleReply(ctx.allocator, true);
}

fn handleSeek(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const entry = resolvePlayer(ctx, payload) orelse return simpleReply(allocator, false);
    const offset = payload.object.get("offset_us").?.integer;
    const args = try dbus.variant.argI64(allocator, offset);
    defer allocator.free(args);
    const reply = ctx.session.callSync(
        entry.bus_name.ptr, MPRIS_PATH, MPRIS_PLAYER_IFACE, "Seek",
        args.ptr, "(x)", "()",
    ) catch return simpleReply(allocator, false);
    ctx.session.freeReply(reply);
    return simpleReply(allocator, true);
}

fn handleSetActive(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = allocator;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const bn_val = payload.object.get("bus_name") orelse return simpleReply(ctx.allocator, false);

    switch (bn_val) {
        .null => {
            if (ctx.active_bus_name) |old| {
                ctx.allocator.free(old);
                ctx.active_bus_name = null;
            }
        },
        .string => |s| {
            if (findPlayer(ctx, s) == null) return simpleReply(ctx.allocator, false);
            setActiveByBusName(ctx, s) catch return simpleReply(ctx.allocator, false);
        },
        else => return simpleReply(ctx.allocator, false),
    }

    publishActive(ctx);
    return simpleReply(ctx.allocator, true);
}

fn simpleReply(allocator: std.mem.Allocator, ok: bool) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, try allocator.dupe(u8, "ok"), .{ .bool = ok });
    return .{ .object = obj };
}

// ---------------------------------------------------------------------------
// Publishing
// ---------------------------------------------------------------------------

fn publishPlayers(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr: std.json.Array = .init(a);
    for (liveSlices(ctx)) |*entry| {
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "bus_name", .{ .string = entry.bus_name }) catch return;
        obj.put(a, "playback_status", .{ .string = entry.status.jsonName() }) catch return;
        obj.put(a, "position_us", .{ .integer = entry.position_us }) catch return;

        var meta: std.json.ObjectMap = .empty;
        meta.put(a, "title",     if (entry.title)   |v| .{ .string = v } else .null) catch return;
        meta.put(a, "artist",    if (entry.artist)  |v| .{ .string = v } else .null) catch return;
        meta.put(a, "album",     if (entry.album)   |v| .{ .string = v } else .null) catch return;
        meta.put(a, "art_url",   if (entry.art_url) |v| .{ .string = v } else .null) catch return;
        meta.put(a, "length_us", if (entry.length_us) |v| .{ .integer = v } else .null) catch return;
        obj.put(a, "metadata", .{ .object = meta }) catch return;

        arr.append(.{ .object = obj }) catch return;
    }

    var root: std.json.ObjectMap = .empty;
    root.put(a, "players", .{ .array = arr }) catch return;

    ctx.broker.publish("media.players", .{ .object = root }) catch |err|
        log.warn("publish media.players: {s}", .{@errorName(err)});
}

fn publishActive(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "bus_name",
        if (ctx.active_bus_name) |n| .{ .string = n } else .null,
    ) catch return;

    ctx.broker.publish("media.active", .{ .object = obj }) catch |err|
        log.warn("publish media.active: {s}", .{@errorName(err)});
}

fn cStr(ptr: [*c]const u8) [*:0]const u8 {
    return @ptrCast(ptr);
}
