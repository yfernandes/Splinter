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

const LocalSubscription = struct {
    channel: []const u8,
    context: *anyopaque,
    callback: *const fn (*anyopaque, []const u8, std.json.Value) void,
};

pub const Broker = struct {
    allocator: std.mem.Allocator,
    subscriptions: std.ArrayList(Subscription) = .empty,
    commands: std.ArrayList(Command) = .empty,
    outbound: std.ArrayList(Outbound) = .empty,
    last_values: std.StringHashMap([]const u8),
    local_subscriptions: std.ArrayList(LocalSubscription) = .empty,

    pub fn init(allocator: std.mem.Allocator) Broker {
        return .{
            .allocator = allocator,
            .last_values = std.StringHashMap([]const u8).init(allocator),
            .local_subscriptions = .empty,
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

        for (self.local_subscriptions.items) |ls| {
            self.allocator.free(ls.channel);
        }
        self.local_subscriptions.deinit(self.allocator);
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

        // Fire in-process subscribers (e.g. Lua runtime) synchronously.
        // Must be called on the GLib main thread — same constraint as publish itself.
        for (self.local_subscriptions.items) |ls| {
            if (matches(ls.channel, channel)) {
                ls.callback(ls.context, channel, payload);
            }
        }
    }

    /// Register an in-process subscriber.  `callback` is called synchronously
    /// from publish() on the GLib main thread for every matching event.
    pub fn subscribeLocal(
        self: *Broker,
        channel: []const u8,
        context: *anyopaque,
        callback: *const fn (*anyopaque, []const u8, std.json.Value) void,
    ) !void {
        const owned = try self.allocator.dupe(u8, channel);
        errdefer self.allocator.free(owned);
        try self.local_subscriptions.append(self.allocator, .{
            .channel = owned,
            .context = context,
            .callback = callback,
        });
    }

    /// Return the most recently published JSON bytes for `channel`, or null.
    /// The returned slice is broker-owned and valid until the next publish on this channel.
    pub fn getLastValue(self: *const Broker, channel: []const u8) ?[]const u8 {
        return self.last_values.get(channel);
    }

    /// Dispatch a command directly and return the reply payload.
    /// Bypasses the outbound queue — intended for synchronous callers (e.g. Lua).
    /// The reply is allocated from `arena`; caller owns it.
    pub fn dispatchCommandSync(
        self: *Broker,
        channel: []const u8,
        payload: std.json.Value,
        arena: std.mem.Allocator,
    ) !std.json.Value {
        schema.validateCommandPayload(self.allocator, channel, payload) catch |err| switch (err) {
            error.UnknownCommand => return error.UnknownCommand,
            error.InvalidPayload => return error.InvalidPayload,
            else => return err,
        };

        const handler = self.findCommand(channel) orelse return error.HandlerNotRegistered;
        const response = try handler.call(handler.context, arena, payload);

        schema.validateReplyPayload(self.allocator, channel, response) catch |err| {
            deinitJsonValue(arena, response);
            return err;
        };

        return response;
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
