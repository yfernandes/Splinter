const std = @import("std");

pub const SchemaError = error{
    UnknownChannel,
    UnknownCommand,
    InvalidPayload,
};

pub const HyprlandWorkspace = struct {
    id: i64,
    name: []const u8,
    monitor: []const u8,
    active: bool,
};

pub const AudioSinkDefault = struct {
    volume: u32,
    muted: bool,
};

pub const MonitorInfo = struct {
    id: i64,
    connector: []const u8,
    x: i64,
    y: i64,
    width: i64,
    height: i64,
    scale: f64,
};

pub const MonitorList = struct {
    monitors: []const MonitorInfo,
};

pub const HyprlandFocusArgs = struct {
    target: []const u8,
};

pub const HyprlandFocusReply = struct {
    focused: bool,
};

pub const Event = struct {
    channel: []const u8,
    payload: type,
};

pub const Command = struct {
    channel: []const u8,
    args: type,
    reply: type,
};

pub const events = [_]Event{
    .{ .channel = "hyprland.workspaces", .payload = HyprlandWorkspace },
    .{ .channel = "audio.sink.default", .payload = AudioSinkDefault },
    .{ .channel = "shell.monitors", .payload = MonitorList },
};

pub const commands = [_]Command{
    .{ .channel = "hyprland.focus", .args = HyprlandFocusArgs, .reply = HyprlandFocusReply },
};

pub fn isEventChannel(channel: []const u8) bool {
    inline for (events) |entry| {
        if (std.mem.eql(u8, entry.channel, channel)) return true;
    }
    return false;
}

pub fn isCommandChannel(channel: []const u8) bool {
    inline for (commands) |entry| {
        if (std.mem.eql(u8, entry.channel, channel)) return true;
    }
    return false;
}

pub fn isKnownChannel(channel: []const u8) bool {
    return isEventChannel(channel) or isCommandChannel(channel);
}

pub fn isKnownPrefixSubscription(pattern: []const u8) bool {
    if (!std.mem.endsWith(u8, pattern, ".*")) return false;
    const prefix = pattern[0 .. pattern.len - 1];

    inline for (events) |entry| {
        if (std.mem.startsWith(u8, entry.channel, prefix) and entry.channel.len > prefix.len) {
            return true;
        }
    }
    return false;
}

pub fn validateEventPayload(allocator: std.mem.Allocator, channel: []const u8, payload: std.json.Value) SchemaError!void {
    inline for (events) |entry| {
        if (std.mem.eql(u8, entry.channel, channel)) {
            validatePayload(entry.payload, allocator, payload) catch return error.InvalidPayload;
            return;
        }
    }
    return error.UnknownChannel;
}

pub fn validateCommandPayload(allocator: std.mem.Allocator, channel: []const u8, payload: std.json.Value) SchemaError!void {
    inline for (commands) |entry| {
        if (std.mem.eql(u8, entry.channel, channel)) {
            validatePayload(entry.args, allocator, payload) catch return error.InvalidPayload;
            return;
        }
    }
    return error.UnknownCommand;
}

pub fn validateReplyPayload(allocator: std.mem.Allocator, channel: []const u8, payload: std.json.Value) SchemaError!void {
    inline for (commands) |entry| {
        if (std.mem.eql(u8, entry.channel, channel)) {
            validatePayload(entry.reply, allocator, payload) catch return error.InvalidPayload;
            return;
        }
    }
    return error.UnknownCommand;
}

fn validatePayload(comptime T: type, allocator: std.mem.Allocator, payload: std.json.Value) !void {
    const parsed = try std.json.parseFromValue(T, allocator, payload, .{
        .ignore_unknown_fields = false,
    });
    defer parsed.deinit();
}

test "schema validates registered event payloads and rejects drift" {
    var workspace: std.json.ObjectMap = .empty;
    defer workspace.deinit(std.testing.allocator);
    try workspace.put(std.testing.allocator, "id", .{ .integer = 1 });
    try workspace.put(std.testing.allocator, "name", .{ .string = "1" });
    try workspace.put(std.testing.allocator, "monitor", .{ .string = "DP-1" });
    try workspace.put(std.testing.allocator, "active", .{ .bool = true });

    try validateEventPayload(std.testing.allocator, "hyprland.workspaces", .{ .object = workspace });

    try std.testing.expectError(
        error.UnknownChannel,
        validateEventPayload(std.testing.allocator, "hyprland.unknown", .{ .object = workspace }),
    );

    var invalid: std.json.ObjectMap = .empty;
    defer invalid.deinit(std.testing.allocator);
    try invalid.put(std.testing.allocator, "id", .{ .integer = 1 });
    try invalid.put(std.testing.allocator, "name", .{ .string = "1" });

    try std.testing.expectError(
        error.InvalidPayload,
        validateEventPayload(std.testing.allocator, "hyprland.workspaces", .{ .object = invalid }),
    );
}

test "schema validates command args and replies" {
    var args: std.json.ObjectMap = .empty;
    defer args.deinit(std.testing.allocator);
    try args.put(std.testing.allocator, "target", .{ .string = "term" });

    try validateCommandPayload(std.testing.allocator, "hyprland.focus", .{ .object = args });

    var reply: std.json.ObjectMap = .empty;
    defer reply.deinit(std.testing.allocator);
    try reply.put(std.testing.allocator, "focused", .{ .bool = true });

    try validateReplyPayload(std.testing.allocator, "hyprland.focus", .{ .object = reply });
}
