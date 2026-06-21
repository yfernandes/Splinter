const std = @import("std");
const broker_mod = @import("broker.zig");

const Broker = broker_mod.Broker;
const Envelope = broker_mod.Envelope;
const Outbound = broker_mod.Outbound;

fn boolValue(value: bool) std.json.Value {
    return .{ .bool = value };
}

fn ownedStringValue(allocator: std.mem.Allocator, value: []const u8) !std.json.Value {
    return .{ .string = try allocator.dupe(u8, value) };
}

fn deinitJsonValue(allocator: std.mem.Allocator, value: std.json.Value) void {
    switch (value) {
        .number_string, .string => |owned| allocator.free(owned),
        .array => |array_value| {
            var array = array_value;
            for (array.items) |item| deinitJsonValue(allocator, item);
            array.deinit();
        },
        .object => |object_value| {
            var object = object_value;
            var it = object.iterator();
            while (it.next()) |entry| {
                allocator.free(entry.key_ptr.*);
                deinitJsonValue(allocator, entry.value_ptr.*);
            }
            object.deinit(allocator);
        },
        else => {},
    }
}

fn putOwned(object: *std.json.ObjectMap, allocator: std.mem.Allocator, key: []const u8, value: std.json.Value) !void {
    errdefer deinitJsonValue(allocator, value);
    const owned_key = try allocator.dupe(u8, key);
    errdefer allocator.free(owned_key);
    try object.put(allocator, owned_key, value);
}

fn stringField(value: std.json.Value, field: []const u8) []const u8 {
    return value.object.get(field).?.string;
}

fn boolField(value: std.json.Value, field: []const u8) bool {
    return value.object.get(field).?.bool;
}

fn audioSinkValue(allocator: std.mem.Allocator, volume: i64, muted: bool) !std.json.Value {
    var object: std.json.ObjectMap = .empty;
    errdefer deinitJsonValue(allocator, .{ .object = object });
    try putOwned(&object, allocator, "volume", .{ .integer = volume });
    try putOwned(&object, allocator, "muted", .{ .bool = muted });
    return .{ .object = object };
}

fn parseOutbound(item: Outbound) !std.json.Parsed(Envelope) {
    return Envelope.parse(std.testing.allocator, item.bytes);
}

test "matching supports exact channels and trailing wildcard prefixes" {
    try std.testing.expect(broker_mod.matches("hyprland.workspaces", "hyprland.workspaces"));
    try std.testing.expect(!broker_mod.matches("hyprland.workspaces", "hyprland.monitors"));
    try std.testing.expect(broker_mod.matches("hyprland.*", "hyprland.workspaces"));
    try std.testing.expect(broker_mod.matches("hyprland.*", "hyprland.monitors.active"));
    try std.testing.expect(!broker_mod.matches("hyprland.*", "hyprland"));
    try std.testing.expect(!broker_mod.matches("hyprland.*", "audio.sink.default"));
}

test "publish queues events for exact and prefix subscribers" {
    var broker = Broker.init(std.testing.allocator);
    defer broker.deinit();

    try broker.subscribe("ui-a", "audio.sink.default");
    try broker.subscribe("ui-b", "audio.*");
    try broker.subscribe("ui-c", "hyprland.*");

    const payload = try audioSinkValue(std.testing.allocator, 72, false);
    defer deinitJsonValue(std.testing.allocator, payload);

    try broker.publish("audio.sink.default", payload);

    const first = broker.drainOne().?;
    defer {
        std.testing.allocator.free(first.client_id.?);
        std.testing.allocator.free(first.bytes);
    }
    const first_msg = try parseOutbound(first);
    defer first_msg.deinit();
    try std.testing.expectEqualStrings("ui-a", first.client_id.?);
    try std.testing.expectEqual(.event, first_msg.value.type);
    try std.testing.expectEqual(@as(i64, 72), first_msg.value.payload.object.get("volume").?.integer);

    const second = broker.drainOne().?;
    defer {
        std.testing.allocator.free(second.client_id.?);
        std.testing.allocator.free(second.bytes);
    }
    const second_msg = try parseOutbound(second);
    defer second_msg.deinit();
    try std.testing.expectEqualStrings("ui-b", second.client_id.?);
    try std.testing.expectEqual(.event, second_msg.value.type);
    try std.testing.expectEqual(@as(i64, 72), second_msg.value.payload.object.get("volume").?.integer);

    try std.testing.expect(broker.drainOne() == null);
}

test "subscribe replays cached last value only to new subscriber" {
    var broker = Broker.init(std.testing.allocator);
    defer broker.deinit();

    const payload = try audioSinkValue(std.testing.allocator, 72, true);
    defer deinitJsonValue(std.testing.allocator, payload);

    try broker.publish("audio.sink.default", payload);
    try broker.subscribe("ui-a", "audio.*");

    const replay = broker.drainOne().?;
    defer {
        std.testing.allocator.free(replay.client_id.?);
        std.testing.allocator.free(replay.bytes);
    }
    const msg = try parseOutbound(replay);
    defer msg.deinit();

    try std.testing.expectEqualStrings("ui-a", replay.client_id.?);
    try std.testing.expectEqualStrings("audio.sink.default", msg.value.channel.?);
    try std.testing.expectEqual(@as(i64, 72), msg.value.payload.object.get("volume").?.integer);
    try std.testing.expectEqual(true, msg.value.payload.object.get("muted").?.bool);
    try std.testing.expect(broker.drainOne() == null);
}

const EchoContext = struct {
    fail: bool = false,
};

fn echoCommand(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *EchoContext = @ptrCast(@alignCast(context));
    if (ctx.fail) return error.CommandFailed;

    var object: std.json.ObjectMap = .empty;
    errdefer deinitJsonValue(allocator, .{ .object = object });
    try putOwned(&object, allocator, "focused", boolValue(std.mem.eql(u8, stringField(payload, "target"), "term")));
    return .{ .object = object };
}

test "command handlers emit correlated replies" {
    var broker = Broker.init(std.testing.allocator);
    defer broker.deinit();

    var ctx: EchoContext = .{};
    try broker.registerCommand("hyprland.focus", .{
        .context = &ctx,
        .call = echoCommand,
    });

    const inbound = try Envelope.parse(
        std.testing.allocator,
        "{\"v\":1,\"type\":\"command\",\"id\":\"cmd-1\",\"channel\":\"hyprland.focus\",\"payload\":{\"target\":\"term\"}}",
    );
    defer inbound.deinit();

    try broker.handle("ui-a", inbound.value);

    const reply = broker.drainOne().?;
    defer {
        std.testing.allocator.free(reply.client_id.?);
        std.testing.allocator.free(reply.bytes);
    }
    const msg = try parseOutbound(reply);
    defer msg.deinit();

    try std.testing.expectEqualStrings("ui-a", reply.client_id.?);
    try std.testing.expectEqual(.reply, msg.value.type);
    try std.testing.expectEqualStrings("cmd-1", msg.value.id.?);
    try std.testing.expectEqualStrings("hyprland.focus", msg.value.channel.?);
    try std.testing.expectEqual(true, boolField(msg.value.payload, "focused"));
}

test "handler failures emit correlated error envelopes" {
    var broker = Broker.init(std.testing.allocator);
    defer broker.deinit();

    var ctx: EchoContext = .{ .fail = true };
    try broker.registerCommand("hyprland.focus", .{
        .context = &ctx,
        .call = echoCommand,
    });

    const inbound = try Envelope.parse(
        std.testing.allocator,
        "{\"v\":1,\"type\":\"command\",\"id\":\"cmd-2\",\"channel\":\"hyprland.focus\",\"payload\":{\"target\":\"term\"}}",
    );
    defer inbound.deinit();

    try broker.handle("ui-a", inbound.value);

    const err = broker.drainOne().?;
    defer {
        std.testing.allocator.free(err.client_id.?);
        std.testing.allocator.free(err.bytes);
    }
    const msg = try parseOutbound(err);
    defer msg.deinit();

    try std.testing.expectEqual(.@"error", msg.value.type);
    try std.testing.expectEqualStrings("cmd-2", msg.value.id.?);
    try std.testing.expectEqualStrings("internal", stringField(msg.value.payload, "code"));
    try std.testing.expectEqualStrings("CommandFailed", stringField(msg.value.payload, "message"));
}

test "broker rejects unknown event channels and invalid payloads" {
    var broker = Broker.init(std.testing.allocator);
    defer broker.deinit();

    try std.testing.expectError(error.UnknownChannel, broker.publish("hyprland.unknown", .{ .object = .empty }));
    try std.testing.expectError(error.InvalidPayload, broker.publish("hyprland.workspaces", .{ .object = .empty }));
    try std.testing.expectError(error.InvalidPayload, broker.publish("hyprland.clients", .{ .object = .empty }));
}

test "invalid command payload emits a correlated schema error before handler dispatch" {
    var broker = Broker.init(std.testing.allocator);
    defer broker.deinit();

    var ctx: EchoContext = .{};
    try broker.registerCommand("hyprland.focus", .{
        .context = &ctx,
        .call = echoCommand,
    });

    const inbound = try Envelope.parse(
        std.testing.allocator,
        "{\"v\":1,\"type\":\"command\",\"id\":\"cmd-3\",\"channel\":\"hyprland.focus\",\"payload\":{\"name\":\"term\"}}",
    );
    defer inbound.deinit();

    try broker.handle("ui-a", inbound.value);

    const err = broker.drainOne().?;
    defer {
        std.testing.allocator.free(err.client_id.?);
        std.testing.allocator.free(err.bytes);
    }
    const msg = try parseOutbound(err);
    defer msg.deinit();

    try std.testing.expectEqual(.@"error", msg.value.type);
    try std.testing.expectEqualStrings("cmd-3", msg.value.id.?);
    try std.testing.expectEqualStrings("invalid_payload", stringField(msg.value.payload, "code"));
}

fn stringReplyCommand(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = context;
    _ = payload;

    var object: std.json.ObjectMap = .empty;
    errdefer deinitJsonValue(allocator, .{ .object = object });
    try putOwned(&object, allocator, "focused", boolValue(true));
    try putOwned(&object, allocator, "note", try ownedStringValue(allocator, "owned string"));
    return .{ .object = object };
}

test "handler-owned reply trees free strings and object keys" {
    const object = try stringReplyCommand(undefined, std.testing.allocator, .null);
    deinitJsonValue(std.testing.allocator, object);
}
