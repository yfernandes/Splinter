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
    CapabilityDenied,
    VersionMismatch,
    InvalidPluginNamespace,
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

// --- Plugin identity types ---

pub const IdentifyChannels = struct {
    events: ?[]const []const u8 = null,
    commands: ?[]const []const u8 = null,
};

pub const IdentifyPayload = struct {
    name: []const u8,
    min_core_version: u32 = 1,
    channels: IdentifyChannels = .{},
    subscribe: ?[]const []const u8 = null,
};

pub const PluginIdentity = struct {
    name: []const u8,
    allowed_events: []const []const u8,
    allowed_subscriptions: []const []const u8,
};

const log = std.log.scoped(.broker);

pub const Broker = struct {
    allocator: std.mem.Allocator,
    subscriptions: std.ArrayList(Subscription) = .empty,
    commands: std.ArrayList(Command) = .empty,
    outbound: std.ArrayList(Outbound) = .empty,
    last_values: std.StringHashMap([]const u8),
    local_subscriptions: std.ArrayList(LocalSubscription) = .empty,
    // Plugin support
    dyn_event_channels: std.StringHashMap(void),
    dyn_command_channels: std.StringHashMap(void),
    plugin_identities: std.StringHashMap(PluginIdentity),

    pub fn init(allocator: std.mem.Allocator) Broker {
        return .{
            .allocator = allocator,
            .last_values = std.StringHashMap([]const u8).init(allocator),
            .local_subscriptions = .empty,
            .dyn_event_channels = std.StringHashMap(void).init(allocator),
            .dyn_command_channels = std.StringHashMap(void).init(allocator),
            .plugin_identities = std.StringHashMap(PluginIdentity).init(allocator),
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

        // dyn_event_channels: keys are borrowed from plugin_identities; just deinit the map
        self.dyn_event_channels.deinit();
        self.dyn_command_channels.deinit();

        var id_it = self.plugin_identities.iterator();
        while (id_it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            freePluginIdentity(self.allocator, entry.value_ptr.*);
        }
        self.plugin_identities.deinit();
    }

    pub fn publish(self: *Broker, channel: []const u8, payload: std.json.Value) !void {
        if (!envelope.isValidChannel(channel) or isPrefixSubscription(channel)) return error.InvalidChannel;

        const is_ext = std.mem.startsWith(u8, channel, "ext.");
        if (is_ext) {
            if (!self.dyn_event_channels.contains(channel)) return error.UnknownChannel;
            // ext.* channels have no static schema; any JSON payload is accepted
        } else {
            try schema.validateEventPayload(self.allocator, channel, payload);
        }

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
            .identify => try self.identifyPlugin(client_id, msg.payload),
            .event => {
                if (self.plugin_identities.contains(client_id)) {
                    try self.publishFromPlugin(client_id, msg);
                } else {
                    return error.UnsupportedMessageType;
                }
            },
            .reply, .@"error" => return error.UnsupportedMessageType,
        }
    }

    pub fn subscribe(self: *Broker, client_id: []const u8, channel: []const u8) !void {
        if (!envelope.isValidChannel(channel)) return error.InvalidChannel;

        const is_ext = std.mem.startsWith(u8, channel, "ext.");

        if (isPrefixSubscription(channel)) {
            if (is_ext) {
                if (!self.isDynPrefixSubscription(channel)) return error.UnknownChannel;
            } else {
                if (!schema.isKnownPrefixSubscription(channel)) return error.UnknownChannel;
            }
        } else if (is_ext) {
            if (!self.dyn_event_channels.contains(channel)) return error.UnknownChannel;
        } else if (!schema.isEventChannel(channel)) {
            return error.UnknownChannel;
        }

        // Capability check for identified plugin clients
        if (self.plugin_identities.get(client_id)) |identity| {
            var allowed = false;
            for (identity.allowed_subscriptions) |decl| {
                if (std.mem.eql(u8, decl, channel) or matches(decl, channel)) {
                    allowed = true;
                    break;
                }
            }
            if (!allowed) return error.CapabilityDenied;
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

    /// Process an identify handshake from a plugin client.
    pub fn identifyPlugin(self: *Broker, client_id: []const u8, payload: std.json.Value) !void {
        const parsed = std.json.parseFromValue(IdentifyPayload, self.allocator, payload, .{
            .ignore_unknown_fields = true,
        }) catch {
            try self.enqueueError(client_id, "0", null, .invalid_payload, "invalid identify payload");
            return error.InvalidPayload;
        };
        defer parsed.deinit();
        const p = parsed.value;

        if (p.min_core_version > envelope.version) {
            try self.enqueueError(client_id, "0", null, .unsupported_version, "plugin requires newer core version");
            return error.VersionMismatch;
        }

        // Build required namespace prefix: "ext.<name>."
        const required_prefix = try std.fmt.allocPrint(self.allocator, "ext.{s}.", .{p.name});
        defer self.allocator.free(required_prefix);

        const events = p.channels.events orelse &.{};
        const commands = p.channels.commands orelse &.{};
        const subscribes = p.subscribe orelse &.{};

        for (events) |ch| {
            if (!std.mem.startsWith(u8, ch, required_prefix) or !envelope.isValidChannel(ch)) {
                try self.enqueueError(client_id, "0", null, .invalid_payload, "event channel must match ext.<name>.* namespace");
                return error.InvalidPluginNamespace;
            }
        }
        for (commands) |ch| {
            if (!std.mem.startsWith(u8, ch, required_prefix) or !envelope.isValidChannel(ch)) {
                try self.enqueueError(client_id, "0", null, .invalid_payload, "command channel must match ext.<name>.* namespace");
                return error.InvalidPluginNamespace;
            }
        }

        // Build owned event channels array (keys borrowed by dyn_event_channels)
        const owned_events = try self.allocator.alloc([]const u8, events.len);
        var ei: usize = 0;
        errdefer {
            for (owned_events[0..ei]) |ev| self.allocator.free(ev);
            self.allocator.free(owned_events);
        }
        for (events) |ch| {
            owned_events[ei] = try self.allocator.dupe(u8, ch);
            ei += 1;
        }

        // Build owned subscriptions array
        const owned_subs = try self.allocator.alloc([]const u8, subscribes.len);
        var si: usize = 0;
        errdefer {
            for (owned_subs[0..si]) |sub| self.allocator.free(sub);
            self.allocator.free(owned_subs);
        }
        for (subscribes) |sub| {
            owned_subs[si] = try self.allocator.dupe(u8, sub);
            si += 1;
        }

        // Register dynamic event channels (borrowed keys from owned_events)
        for (owned_events) |ch| {
            try self.dyn_event_channels.put(ch, {});
        }

        // Register dynamic command channels (owned keys)
        for (commands) |ch| {
            const owned_ch = try self.allocator.dupe(u8, ch);
            errdefer self.allocator.free(owned_ch);
            try self.dyn_command_channels.put(owned_ch, {});
        }

        const owned_name = try self.allocator.dupe(u8, p.name);
        errdefer self.allocator.free(owned_name);
        const owned_cid = try self.allocator.dupe(u8, client_id);
        errdefer self.allocator.free(owned_cid);

        try self.plugin_identities.put(owned_cid, PluginIdentity{
            .name = owned_name,
            .allowed_events = owned_events,
            .allowed_subscriptions = owned_subs,
        });

        log.info("plugin '{s}' identified on {s}: events={d} subs={d}", .{ p.name, client_id, events.len, subscribes.len });
    }

    /// Called when a plugin connection closes — cleans up identity, subscriptions, and dynamic channels.
    pub fn onPluginDisconnected(self: *Broker, client_id: []const u8) void {
        if (self.plugin_identities.fetchRemove(client_id)) |kv| {
            const identity = kv.value;
            // Remove ext channels — keys are borrowed from identity.allowed_events, don't free them
            for (identity.allowed_events) |ch| {
                _ = self.dyn_event_channels.remove(ch);
            }
            self.allocator.free(kv.key);
            freePluginIdentity(self.allocator, identity);
        }
        self.removeClientSubscriptions(client_id);
        // Discard any queued outbound items for this client
        var i: usize = 0;
        while (i < self.outbound.items.len) {
            const item = self.outbound.items[i];
            if (item.client_id) |id| {
                if (std.mem.eql(u8, id, client_id)) {
                    self.allocator.free(id);
                    self.allocator.free(item.bytes);
                    _ = self.outbound.orderedRemove(i);
                    continue;
                }
            }
            i += 1;
        }
    }

    fn publishFromPlugin(self: *Broker, client_id: []const u8, msg: Envelope) !void {
        const channel = msg.channel orelse return error.MissingChannel;
        const identity = self.plugin_identities.get(client_id) orelse return error.UnsupportedMessageType;
        var allowed = false;
        for (identity.allowed_events) |ev| {
            if (std.mem.eql(u8, ev, channel)) {
                allowed = true;
                break;
            }
        }
        if (!allowed) return error.CapabilityDenied;
        try self.publish(channel, msg.payload);
    }

    fn removeClientSubscriptions(self: *Broker, client_id: []const u8) void {
        var i: usize = 0;
        while (i < self.subscriptions.items.len) {
            const sub = self.subscriptions.items[i];
            if (std.mem.eql(u8, sub.client_id, client_id)) {
                self.allocator.free(sub.client_id);
                self.allocator.free(sub.channel);
                _ = self.subscriptions.orderedRemove(i);
            } else {
                i += 1;
            }
        }
    }

    fn isDynPrefixSubscription(self: *const Broker, pattern: []const u8) bool {
        if (!std.mem.endsWith(u8, pattern, ".*")) return false;
        const prefix = pattern[0 .. pattern.len - 1]; // e.g. "ext.hello."
        var it = self.dyn_event_channels.keyIterator();
        while (it.next()) |key| {
            if (std.mem.startsWith(u8, key.*, prefix) and key.len > prefix.len) return true;
        }
        return false;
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

fn freePluginIdentity(allocator: std.mem.Allocator, identity: PluginIdentity) void {
    allocator.free(identity.name);
    for (identity.allowed_events) |ev| allocator.free(ev);
    allocator.free(identity.allowed_events);
    for (identity.allowed_subscriptions) |sub| allocator.free(sub);
    allocator.free(identity.allowed_subscriptions);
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
