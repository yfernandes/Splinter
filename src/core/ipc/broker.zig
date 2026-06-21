const std = @import("std");
const envelope = @import("envelope.zig");
const schema = @import("schema.zig");

pub const Envelope = envelope.Envelope;
pub const ErrorPayload = envelope.ErrorPayload;

pub const BrokerError = error{
    InvalidChannel,
    UnknownChannel,
    InvalidPayload,
    MissingChannel,
    MissingCorrelationId,
    UnsupportedMessageType,
};

pub const Outbound = struct {
    client_id: ?[]const u8,
    bytes: []const u8,
};

pub const Handler = struct {
    context: *anyopaque,
    /// Reply tree must be heap-allocated via the passed allocator; broker frees it after serialization.
    call: *const fn (context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value,
};

const Subscription = struct {
    client_id: []const u8,
    channel: []const u8,
};

const Command = struct {
    channel: []const u8,
    handler: Handler,
};

pub const Broker = struct {
    allocator: std.mem.Allocator,
    subscriptions: std.ArrayList(Subscription) = .empty,
    commands: std.ArrayList(Command) = .empty,
    outbound: std.ArrayList(Outbound) = .empty,
    last_values: std.StringHashMap([]const u8),

    pub fn init(allocator: std.mem.Allocator) Broker {
        return .{
            .allocator = allocator,
            .last_values = std.StringHashMap([]const u8).init(allocator),
        };
    }

    pub fn deinit(self: *Broker) void {
        for (self.subscriptions.items) |sub| {
            self.allocator.free(sub.client_id);
            self.allocator.free(sub.channel);
        }
        self.subscriptions.deinit(self.allocator);

        for (self.commands.items) |cmd| {
            self.allocator.free(cmd.channel);
        }
        self.commands.deinit(self.allocator);

        self.clearOutbound();
        self.outbound.deinit(self.allocator);

        var cache_it = self.last_values.iterator();
        while (cache_it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.*);
        }
        self.last_values.deinit();
    }

    pub fn publish(self: *Broker, channel: []const u8, payload: std.json.Value) !void {
        if (!envelope.isValidChannel(channel) or isPrefixSubscription(channel)) return error.InvalidChannel;
        try schema.validateEventPayload(self.allocator, channel, payload);

        try self.rememberLastValue(channel, payload);

        for (self.subscriptions.items) |sub| {
            if (matches(sub.channel, channel)) {
                try self.enqueueEvent(sub.client_id, channel, payload);
            }
        }
    }

    pub fn handle(self: *Broker, client_id: []const u8, msg: Envelope) !void {
        try msg.validate();

        switch (msg.type) {
            .subscribe => try self.subscribe(client_id, msg.channel.?),
            .unsubscribe => try self.unsubscribe(client_id, msg.channel.?),
            .command => try self.dispatchCommand(client_id, msg),
            .event, .reply, .@"error" => return error.UnsupportedMessageType,
        }
    }

    pub fn subscribe(self: *Broker, client_id: []const u8, channel: []const u8) !void {
        if (!envelope.isValidChannel(channel)) return error.InvalidChannel;
        if (isPrefixSubscription(channel)) {
            if (!schema.isKnownPrefixSubscription(channel)) return error.UnknownChannel;
        } else if (!schema.isEventChannel(channel)) {
            return error.UnknownChannel;
        }

        for (self.subscriptions.items) |sub| {
            if (std.mem.eql(u8, sub.client_id, client_id) and std.mem.eql(u8, sub.channel, channel)) {
                try self.replayCached(client_id, channel);
                return;
            }
        }

        const owned_client_id = try self.allocator.dupe(u8, client_id);
        errdefer self.allocator.free(owned_client_id);
        const owned_channel = try self.allocator.dupe(u8, channel);
        errdefer self.allocator.free(owned_channel);

        try self.subscriptions.append(self.allocator, .{
            .client_id = owned_client_id,
            .channel = owned_channel,
        });

        try self.replayCached(client_id, channel);
    }

    pub fn unsubscribe(self: *Broker, client_id: []const u8, channel: []const u8) !void {
        if (!envelope.isValidChannel(channel)) return error.InvalidChannel;

        var i: usize = 0;
        while (i < self.subscriptions.items.len) {
            const sub = self.subscriptions.items[i];
            if (std.mem.eql(u8, sub.client_id, client_id) and std.mem.eql(u8, sub.channel, channel)) {
                self.allocator.free(sub.client_id);
                self.allocator.free(sub.channel);
                _ = self.subscriptions.orderedRemove(i);
                return;
            }
            i += 1;
        }
    }

    pub fn registerCommand(self: *Broker, channel: []const u8, handler: Handler) !void {
        if (!envelope.isValidChannel(channel) or isPrefixSubscription(channel)) return error.InvalidChannel;
        if (!schema.isCommandChannel(channel)) return error.UnknownChannel;

        for (self.commands.items) |*cmd| {
            if (std.mem.eql(u8, cmd.channel, channel)) {
                cmd.handler = handler;
                return;
            }
        }

        const owned_channel = try self.allocator.dupe(u8, channel);
        errdefer self.allocator.free(owned_channel);

        try self.commands.append(self.allocator, .{
            .channel = owned_channel,
            .handler = handler,
        });
    }

    pub fn drainOne(self: *Broker) ?Outbound {
        if (self.outbound.items.len == 0) return null;
        return self.outbound.orderedRemove(0);
    }

    pub fn clearOutbound(self: *Broker) void {
        for (self.outbound.items) |item| {
            if (item.client_id) |id| self.allocator.free(id);
            self.allocator.free(item.bytes);
        }
        self.outbound.clearRetainingCapacity();
    }

    fn dispatchCommand(self: *Broker, client_id: []const u8, msg: Envelope) !void {
        const channel = msg.channel orelse return error.MissingChannel;
        const id = msg.id orelse return error.MissingCorrelationId;

        schema.validateCommandPayload(self.allocator, channel, msg.payload) catch |err| switch (err) {
            error.UnknownCommand => {
                try self.enqueueError(client_id, id, channel, .unknown_command, "unknown command");
                return;
            },
            error.InvalidPayload => {
                try self.enqueueError(client_id, id, channel, .invalid_payload, "invalid command payload");
                return;
            },
            else => return err,
        };

        const handler = self.findCommand(channel) orelse {
            try self.enqueueError(client_id, id, channel, .handler_not_registered, "command handler not registered");
            return;
        };

        const response = handler.call(handler.context, self.allocator, msg.payload) catch |err| {
            try self.enqueueError(client_id, id, channel, .internal, @errorName(err));
            return;
        };
        defer deinitJsonValue(self.allocator, response);

        schema.validateReplyPayload(self.allocator, channel, response) catch |err| {
            try self.enqueueError(client_id, id, channel, .invalid_payload, @errorName(err));
            return;
        };

        try self.enqueueEnvelope(client_id, .{
            .type = .reply,
            .id = id,
            .channel = channel,
            .payload = response,
        });
    }

    fn findCommand(self: *Broker, channel: []const u8) ?Handler {
        for (self.commands.items) |cmd| {
            if (std.mem.eql(u8, cmd.channel, channel)) return cmd.handler;
        }
        return null;
    }

    fn rememberLastValue(self: *Broker, channel: []const u8, payload: std.json.Value) !void {
        const payload_json = try stringifyValue(self.allocator, payload);
        errdefer self.allocator.free(payload_json);

        const gop = try self.last_values.getOrPut(channel);
        if (gop.found_existing) {
            self.allocator.free(gop.value_ptr.*);
            gop.value_ptr.* = payload_json;
        } else {
            gop.key_ptr.* = try self.allocator.dupe(u8, channel);
            gop.value_ptr.* = payload_json;
        }
    }

    fn replayCached(self: *Broker, client_id: []const u8, pattern: []const u8) !void {
        var it = self.last_values.iterator();
        while (it.next()) |entry| {
            if (matches(pattern, entry.key_ptr.*)) {
                const parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, entry.value_ptr.*, .{});
                defer parsed.deinit();
                try self.enqueueEvent(client_id, entry.key_ptr.*, parsed.value);
            }
        }
    }

    fn enqueueEvent(self: *Broker, client_id: []const u8, channel: []const u8, payload: std.json.Value) !void {
        try self.enqueueEnvelope(client_id, .{
            .type = .event,
            .channel = channel,
            .payload = payload,
        });
    }

    fn enqueueError(
        self: *Broker,
        client_id: []const u8,
        id: []const u8,
        channel: ?[]const u8,
        code: envelope.ErrorCode,
        message: []const u8,
    ) !void {
        var object: std.json.ObjectMap = .empty;
        defer object.deinit(self.allocator);
        try object.put(self.allocator, "code", .{ .string = @tagName(code) });
        try object.put(self.allocator, "message", .{ .string = message });

        try self.enqueueEnvelope(client_id, .{
            .type = .@"error",
            .id = id,
            .channel = channel,
            .payload = .{ .object = object },
        });
    }

    fn enqueueEnvelope(self: *Broker, client_id: []const u8, msg: Envelope) !void {
        const bytes = try msg.stringify(self.allocator);
        errdefer self.allocator.free(bytes);
        const owned_client_id = try self.allocator.dupe(u8, client_id);
        errdefer self.allocator.free(owned_client_id);

        try self.outbound.append(self.allocator, .{
            .client_id = owned_client_id,
            .bytes = bytes,
        });
    }
};

pub fn matches(subscription: []const u8, channel: []const u8) bool {
    if (isPrefixSubscription(subscription)) {
        const prefix = subscription[0 .. subscription.len - 1];
        return std.mem.startsWith(u8, channel, prefix) and channel.len > prefix.len;
    }
    return std.mem.eql(u8, subscription, channel);
}

fn isPrefixSubscription(channel: []const u8) bool {
    return channel.len >= 2 and std.mem.endsWith(u8, channel, ".*");
}

fn stringifyValue(allocator: std.mem.Allocator, value: std.json.Value) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();

    try std.json.Stringify.value(value, .{}, &out.writer);
    return out.toOwnedSlice();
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

fn boolValue(value: bool) std.json.Value {
    return .{ .bool = value };
}

fn ownedStringValue(allocator: std.mem.Allocator, value: []const u8) !std.json.Value {
    return .{ .string = try allocator.dupe(u8, value) };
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

fn workspaceValue(allocator: std.mem.Allocator, id: i64, name: []const u8, monitor: []const u8, active: bool) !std.json.Value {
    var object: std.json.ObjectMap = .empty;
    errdefer deinitJsonValue(allocator, .{ .object = object });
    try putOwned(&object, allocator, "id", .{ .integer = id });
    try putOwned(&object, allocator, "name", try ownedStringValue(allocator, name));
    try putOwned(&object, allocator, "monitor", try ownedStringValue(allocator, monitor));
    try putOwned(&object, allocator, "active", .{ .bool = active });
    return .{ .object = object };
}

fn audioSinkValue(allocator: std.mem.Allocator, volume: i64, muted: bool) !std.json.Value {
    var object: std.json.ObjectMap = .empty;
    errdefer deinitJsonValue(allocator, .{ .object = object });
    try putOwned(&object, allocator, "volume", .{ .integer = volume });
    try putOwned(&object, allocator, "muted", .{ .bool = muted });
    return .{ .object = object };
}

fn deinitObjectValue(allocator: std.mem.Allocator, value: std.json.Value) void {
    deinitJsonValue(allocator, value);
}

fn parseOutbound(item: Outbound) !std.json.Parsed(Envelope) {
    return Envelope.parse(std.testing.allocator, item.bytes);
}

test "matching supports exact channels and trailing wildcard prefixes" {
    try std.testing.expect(matches("hyprland.workspaces", "hyprland.workspaces"));
    try std.testing.expect(!matches("hyprland.workspaces", "hyprland.monitors"));
    try std.testing.expect(matches("hyprland.*", "hyprland.workspaces"));
    try std.testing.expect(matches("hyprland.*", "hyprland.monitors.active"));
    try std.testing.expect(!matches("hyprland.*", "hyprland"));
    try std.testing.expect(!matches("hyprland.*", "audio.sink.default"));
}

test "publish queues events for exact and prefix subscribers" {
    var broker = Broker.init(std.testing.allocator);
    defer broker.deinit();

    try broker.subscribe("ui-a", "audio.sink.default");
    try broker.subscribe("ui-b", "audio.*");
    try broker.subscribe("ui-c", "hyprland.*");

    const payload = try audioSinkValue(std.testing.allocator, 72, false);
    defer deinitObjectValue(std.testing.allocator, payload);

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
    defer deinitObjectValue(std.testing.allocator, payload);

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

    // Unknown channel
    try std.testing.expectError(error.UnknownChannel, broker.publish("hyprland.unknown", .{ .object = .empty }));
    // Known channel, wrong payload shape (missing required "workspaces" field)
    try std.testing.expectError(error.InvalidPayload, broker.publish("hyprland.workspaces", .{ .object = .empty }));
    // Known channel, wrong payload shape (missing required "clients" field)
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
