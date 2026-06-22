const std = @import("std");

pub const version: u32 = 1;

pub const DecodeError = error{
    UnsupportedVersion,
    InvalidChannel,
    MissingChannel,
    MissingCorrelationId,
};

pub const MessageType = enum {
    subscribe,
    unsubscribe,
    event,
    command,
    reply,
    @"error",
    identify,
};

pub const ErrorCode = enum {
    bad_request,
    unsupported_version,
    unknown_channel,
    unknown_command,
    handler_not_registered,
    invalid_payload,
    internal,
};

pub const ErrorPayload = struct {
    code: ErrorCode,
    message: []const u8,
};

pub const Envelope = struct {
    v: u32 = version,
    type: MessageType,
    id: ?[]const u8 = null,
    channel: ?[]const u8 = null,
    payload: std.json.Value = .null,

    pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !std.json.Parsed(Envelope) {
        const parsed = try std.json.parseFromSlice(Envelope, allocator, bytes, .{
            .ignore_unknown_fields = false,
        });
        errdefer parsed.deinit();
        try parsed.value.validate();
        return parsed;
    }

    pub fn stringify(self: Envelope, allocator: std.mem.Allocator) ![]u8 {
        try self.validate();

        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();

        try std.json.Stringify.value(self, .{
            .emit_null_optional_fields = false,
        }, &out.writer);

        return out.toOwnedSlice();
    }

    pub fn validate(self: Envelope) DecodeError!void {
        if (self.v != version) return error.UnsupportedVersion;

        switch (self.type) {
            .subscribe, .unsubscribe, .event, .command => {
                const channel = self.channel orelse return error.MissingChannel;
                if (!isValidChannel(channel)) return error.InvalidChannel;
            },
            .reply, .@"error" => {
                _ = self.id orelse return error.MissingCorrelationId;
                if (self.channel) |channel| {
                    if (!isValidChannel(channel)) return error.InvalidChannel;
                }
            },
            .identify => {}, // payload carries manifest; no channel or id required
        }
    }
};

pub fn isValidChannel(channel: []const u8) bool {
    if (channel.len == 0) return false;
    if (channel[0] == '.' or channel[channel.len - 1] == '.') return false;

    var segment_len: usize = 0;
    var saw_star = false;

    for (channel, 0..) |c, i| {
        switch (c) {
            'a'...'z', '0'...'9' => {
                if (saw_star) return false;
                segment_len += 1;
            },
            'A'...'Z' => {
                if (saw_star or segment_len == 0) return false;
                segment_len += 1;
            },
            '-' => {
                if (saw_star or segment_len == 0) return false;
                segment_len += 1;
            },
            '.' => {
                if (segment_len == 0) return false;
                segment_len = 0;
            },
            '*' => {
                if (saw_star or segment_len != 0 or i == 0) return false;
                saw_star = true;
                segment_len = 1;
                if (i != channel.len - 1) return false;
            },
            else => return false,
        }
    }

    return segment_len > 0;
}

test "event envelope parses, validates, and stringifies with opaque payload" {
    const json =
        \\{"v":1,"type":"event","channel":"hyprland.workspaces","payload":{"active":2}}
    ;

    const parsed = try Envelope.parse(std.testing.allocator, json);
    defer parsed.deinit();

    try std.testing.expectEqual(version, parsed.value.v);
    try std.testing.expectEqual(.event, parsed.value.type);
    try std.testing.expectEqualStrings("hyprland.workspaces", parsed.value.channel.?);
    try std.testing.expectEqual(@as(i64, 2), parsed.value.payload.object.get("active").?.integer);

    const encoded = try parsed.value.stringify(std.testing.allocator);
    defer std.testing.allocator.free(encoded);

    const reparsed = try Envelope.parse(std.testing.allocator, encoded);
    defer reparsed.deinit();
    try std.testing.expectEqual(.event, reparsed.value.type);
    try std.testing.expectEqual(@as(i64, 2), reparsed.value.payload.object.get("active").?.integer);
}

test "error envelopes require a correlation id and carry code/message payload" {
    const json =
        \\{"v":1,"type":"error","id":"cmd-7","payload":{"code":"invalid_payload","message":"bad payload"}}
    ;

    const parsed = try Envelope.parse(std.testing.allocator, json);
    defer parsed.deinit();

    try std.testing.expectEqual(.@"error", parsed.value.type);

    const payload = try std.json.parseFromValue(ErrorPayload, std.testing.allocator, parsed.value.payload, .{});
    defer payload.deinit();
    try std.testing.expectEqual(.invalid_payload, payload.value.code);
    try std.testing.expectEqualStrings("bad payload", payload.value.message);
}

test "version and channel validation rejects unsupported wire shapes" {
    try std.testing.expectError(
        error.UnsupportedVersion,
        Envelope.parse(std.testing.allocator, "{\"v\":2,\"type\":\"event\",\"channel\":\"hyprland.workspaces\"}"),
    );

    try std.testing.expectError(
        error.InvalidChannel,
        Envelope.parse(std.testing.allocator, "{\"v\":1,\"type\":\"subscribe\",\"channel\":\"Hyprland.*\"}"),
    );

    try std.testing.expectError(
        error.MissingCorrelationId,
        Envelope.parse(std.testing.allocator, "{\"v\":1,\"type\":\"reply\",\"payload\":{}}"),
    );
}

test "channel names are dotted service-first paths with optional trailing wildcard" {
    try std.testing.expect(isValidChannel("hyprland.workspaces"));
    try std.testing.expect(isValidChannel("audio.sink.default"));
    try std.testing.expect(isValidChannel("audio.setVolume"));
    try std.testing.expect(isValidChannel("hyprland.*"));
    try std.testing.expect(isValidChannel("network.wifi-aps"));

    try std.testing.expect(!isValidChannel(""));
    try std.testing.expect(!isValidChannel(".hyprland"));
    try std.testing.expect(!isValidChannel("hyprland."));
    try std.testing.expect(!isValidChannel("hyprland..workspaces"));
    try std.testing.expect(!isValidChannel("Hyprland.workspaces"));
    try std.testing.expect(!isValidChannel("hyprland.*.active"));
    try std.testing.expect(!isValidChannel("*"));
}
