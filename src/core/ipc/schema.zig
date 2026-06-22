const std = @import("std");

pub const SchemaError = error{
    UnknownChannel,
    UnknownCommand,
    InvalidPayload,
};

// ---- Hyprland event payloads ----

pub const HyprlandWorkspaceItem = struct {
    id: i64,
    name: []const u8,
    monitor: []const u8,
    windows: u32,
    active: bool,
};

pub const HyprlandWorkspaceList = struct {
    workspaces: []const HyprlandWorkspaceItem,
};

pub const HyprlandActiveWorkspace = struct {
    id: i64,
    name: []const u8,
    monitor: []const u8,
};

pub const HyprlandClientItem = struct {
    address: []const u8,
    class: []const u8,
    title: []const u8,
    workspaceId: i64,
    workspaceName: []const u8,
};

pub const HyprlandClientList = struct {
    clients: []const HyprlandClientItem,
};

pub const HyprlandMonitorItem = struct {
    id: i64,
    name: []const u8,
    activeWorkspaceId: i64,
    activeWorkspaceName: []const u8,
    focused: bool,
};

pub const HyprlandMonitorList = struct {
    monitors: []const HyprlandMonitorItem,
};

pub const HyprlandActiveWindow = struct {
    class: []const u8,
    title: []const u8,
};

// ---- Other service payloads ----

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

pub const BrightnessState = struct {
    value: f64,
    raw: u32,
    max: u32,
    device: []const u8,
};

// ---- Sysstat payloads ----

pub const SystemCpu = struct {
    percent: f64,
};

pub const SystemMemory = struct {
    total_kb: i64,
    available_kb: i64,
    used_kb: i64,
    percent: f64,
};

pub const SystemDisk = struct {
    mountpoint: []const u8,
    total_bytes: i64,
    free_bytes: i64,
    used_bytes: i64,
    percent: f64,
};

// ---- Power payloads ----

pub const PowerBatteryStateName = enum {
    unknown,
    charging,
    discharging,
    empty,
    full,
    pending_charge,
    pending_discharge,
};

pub const PowerBattery = struct {
    present: bool,
    state: PowerBatteryStateName,
    percent: ?f64,
    timeTo: ?i64,
    rateW: ?f64,
    onBattery: bool,
};

pub const PowerProfileItem = struct {
    profile: []const u8,
    driver: []const u8,
};

pub const PowerProfile = struct {
    active: ?[]const u8,
    profiles: []const PowerProfileItem,
};

// ---- MPRIS media payloads ----

pub const MediaPlaybackStatus = enum {
    Playing,
    Paused,
    Stopped,
};

pub const MediaMetadata = struct {
    title: ?[]const u8,
    artist: ?[]const u8,
    album: ?[]const u8,
    art_url: ?[]const u8,
    length_us: ?i64,
};

pub const MediaPlayerItem = struct {
    bus_name: []const u8,
    playback_status: MediaPlaybackStatus,
    metadata: MediaMetadata,
    position_us: i64,
};

pub const MediaPlayerList = struct {
    players: []const MediaPlayerItem,
};

pub const MediaActivePlayer = struct {
    bus_name: ?[]const u8,
};

// ---- MPRIS media commands ----

pub const MediaTransportArgs = struct {
    bus_name: ?[]const u8,
};

pub const MediaTransportReply = struct {
    ok: bool,
};

pub const MediaSeekArgs = struct {
    bus_name: ?[]const u8,
    offset_us: i64,
};

pub const MediaSetActiveArgs = struct {
    bus_name: ?[]const u8,
};

// ---- Audio payloads ----

pub const AudioNodeItem = struct {
    id: u32,
    name: []const u8,
    nick: []const u8,
    volume: f64,
    muted: bool,
};

pub const AudioNodeList = struct {
    nodes: []const AudioNodeItem,
};

pub const AudioDefault = struct {
    sink: ?[]const u8,
    source: ?[]const u8,
};

// ---- Audio commands ----

pub const AudioSetVolumeArgs = struct {
    id: u32,
    volume: f64,
};

pub const AudioSetVolumeReply = struct {
    ok: bool,
};

pub const AudioSetMuteArgs = struct {
    id: u32,
    muted: bool,
};

pub const AudioSetMuteReply = struct {
    ok: bool,
};

pub const AudioSetDefaultArgs = struct {
    name: []const u8,
    kind: []const u8,
};

pub const AudioSetDefaultReply = struct {
    ok: bool,
};

// ---- Commands ----

pub const HyprlandFocusArgs = struct {
    target: []const u8,
};

pub const HyprlandFocusReply = struct {
    focused: bool,
};

pub const HyprlandDispatchArgs = struct {
    dispatcher: []const u8,
    args: []const u8,
};

pub const HyprlandDispatchReply = struct {
    ok: bool,
};

pub const BrightnessSetArgs = struct {
    value: f64,
};

pub const BrightnessSetReply = struct {
    ok: bool,
    value: ?f64,
    @"error": ?[]const u8,
};

pub const PowerProfileSetArgs = struct {
    profile: []const u8,
};

pub const PowerProfileSetReply = struct {
    ok: bool,
    profile: []const u8,
    @"error": ?[]const u8,
};

// ---- Registry ----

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
    .{ .channel = "hyprland.workspaces", .payload = HyprlandWorkspaceList },
    .{ .channel = "hyprland.activeworkspace", .payload = HyprlandActiveWorkspace },
    .{ .channel = "hyprland.clients", .payload = HyprlandClientList },
    .{ .channel = "hyprland.monitors", .payload = HyprlandMonitorList },
    .{ .channel = "hyprland.activewindow", .payload = HyprlandActiveWindow },
    .{ .channel = "audio.sink.default", .payload = AudioSinkDefault },
    .{ .channel = "shell.monitors", .payload = MonitorList },
    .{ .channel = "brightness.screen", .payload = BrightnessState },
    .{ .channel = "brightness.keyboard", .payload = BrightnessState },
    .{ .channel = "system.cpu", .payload = SystemCpu },
    .{ .channel = "system.memory", .payload = SystemMemory },
    .{ .channel = "system.disk", .payload = SystemDisk },
    .{ .channel = "power.battery",  .payload = PowerBattery },
    .{ .channel = "power.profile",  .payload = PowerProfile },
    .{ .channel = "audio.sinks",    .payload = AudioNodeList },
    .{ .channel = "audio.sources",  .payload = AudioNodeList },
    .{ .channel = "audio.default",  .payload = AudioDefault },
    .{ .channel = "media.players",  .payload = MediaPlayerList },
    .{ .channel = "media.active",   .payload = MediaActivePlayer },
};

pub const commands = [_]Command{
    .{ .channel = "hyprland.focus", .args = HyprlandFocusArgs, .reply = HyprlandFocusReply },
    .{ .channel = "hyprland.dispatch", .args = HyprlandDispatchArgs, .reply = HyprlandDispatchReply },
    .{ .channel = "brightness.set", .args = BrightnessSetArgs, .reply = BrightnessSetReply },
    .{ .channel = "power.profile.set",  .args = PowerProfileSetArgs,  .reply = PowerProfileSetReply },
    .{ .channel = "audio.setVolume",    .args = AudioSetVolumeArgs,   .reply = AudioSetVolumeReply },
    .{ .channel = "audio.setMute",      .args = AudioSetMuteArgs,     .reply = AudioSetMuteReply },
    .{ .channel = "audio.setDefault",   .args = AudioSetDefaultArgs,  .reply = AudioSetDefaultReply },
    .{ .channel = "media.playpause",    .args = MediaTransportArgs,   .reply = MediaTransportReply },
    .{ .channel = "media.next",         .args = MediaTransportArgs,   .reply = MediaTransportReply },
    .{ .channel = "media.previous",     .args = MediaTransportArgs,   .reply = MediaTransportReply },
    .{ .channel = "media.seek",         .args = MediaSeekArgs,        .reply = MediaTransportReply },
    .{ .channel = "media.setActive",    .args = MediaSetActiveArgs,   .reply = MediaTransportReply },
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

test "schema validates hyprland.workspaces list payload" {
    var ws_item: std.json.ObjectMap = .empty;
    defer ws_item.deinit(std.testing.allocator);
    try ws_item.put(std.testing.allocator, "id", .{ .integer = 1 });
    try ws_item.put(std.testing.allocator, "name", .{ .string = "1" });
    try ws_item.put(std.testing.allocator, "monitor", .{ .string = "DP-1" });
    try ws_item.put(std.testing.allocator, "windows", .{ .integer = 2 });
    try ws_item.put(std.testing.allocator, "active", .{ .bool = true });

    var arr: std.json.Array = .init(std.testing.allocator);
    defer arr.deinit();
    try arr.append(.{ .object = ws_item });

    var root: std.json.ObjectMap = .empty;
    defer root.deinit(std.testing.allocator);
    try root.put(std.testing.allocator, "workspaces", .{ .array = arr });

    try validateEventPayload(std.testing.allocator, "hyprland.workspaces", .{ .object = root });

    // Missing required field → InvalidPayload
    var empty: std.json.ObjectMap = .empty;
    defer empty.deinit(std.testing.allocator);
    try std.testing.expectError(
        error.InvalidPayload,
        validateEventPayload(std.testing.allocator, "hyprland.workspaces", .{ .object = empty }),
    );

    // Unknown channel → UnknownChannel
    try std.testing.expectError(
        error.UnknownChannel,
        validateEventPayload(std.testing.allocator, "hyprland.unknown", .{ .object = root }),
    );
}

test "schema validates hyprland.activeworkspace payload" {
    var obj: std.json.ObjectMap = .empty;
    defer obj.deinit(std.testing.allocator);
    try obj.put(std.testing.allocator, "id", .{ .integer = 3 });
    try obj.put(std.testing.allocator, "name", .{ .string = "3" });
    try obj.put(std.testing.allocator, "monitor", .{ .string = "DP-1" });
    try validateEventPayload(std.testing.allocator, "hyprland.activeworkspace", .{ .object = obj });
}

test "schema validates hyprland.clients list payload" {
    var item: std.json.ObjectMap = .empty;
    defer item.deinit(std.testing.allocator);
    try item.put(std.testing.allocator, "address", .{ .string = "0xdeadbeef" });
    try item.put(std.testing.allocator, "class", .{ .string = "kitty" });
    try item.put(std.testing.allocator, "title", .{ .string = "tmux" });
    try item.put(std.testing.allocator, "workspaceId", .{ .integer = 1 });
    try item.put(std.testing.allocator, "workspaceName", .{ .string = "1" });

    var arr: std.json.Array = .init(std.testing.allocator);
    defer arr.deinit();
    try arr.append(.{ .object = item });

    var root: std.json.ObjectMap = .empty;
    defer root.deinit(std.testing.allocator);
    try root.put(std.testing.allocator, "clients", .{ .array = arr });

    try validateEventPayload(std.testing.allocator, "hyprland.clients", .{ .object = root });
}

test "schema validates hyprland.monitors list payload" {
    var item: std.json.ObjectMap = .empty;
    defer item.deinit(std.testing.allocator);
    try item.put(std.testing.allocator, "id", .{ .integer = 0 });
    try item.put(std.testing.allocator, "name", .{ .string = "DP-1" });
    try item.put(std.testing.allocator, "activeWorkspaceId", .{ .integer = 1 });
    try item.put(std.testing.allocator, "activeWorkspaceName", .{ .string = "1" });
    try item.put(std.testing.allocator, "focused", .{ .bool = true });

    var arr: std.json.Array = .init(std.testing.allocator);
    defer arr.deinit();
    try arr.append(.{ .object = item });

    var root: std.json.ObjectMap = .empty;
    defer root.deinit(std.testing.allocator);
    try root.put(std.testing.allocator, "monitors", .{ .array = arr });

    try validateEventPayload(std.testing.allocator, "hyprland.monitors", .{ .object = root });
}

test "schema validates hyprland.activewindow payload" {
    var obj: std.json.ObjectMap = .empty;
    defer obj.deinit(std.testing.allocator);
    try obj.put(std.testing.allocator, "class", .{ .string = "firefox" });
    try obj.put(std.testing.allocator, "title", .{ .string = "GitHub" });
    try validateEventPayload(std.testing.allocator, "hyprland.activewindow", .{ .object = obj });
}

test "schema validates power payloads and profile command" {
    var battery: std.json.ObjectMap = .empty;
    defer battery.deinit(std.testing.allocator);
    try battery.put(std.testing.allocator, "present", .{ .bool = true });
    try battery.put(std.testing.allocator, "state", .{ .string = "discharging" });
    try battery.put(std.testing.allocator, "percent", .{ .float = 0.42 });
    try battery.put(std.testing.allocator, "timeTo", .{ .integer = 3600 });
    try battery.put(std.testing.allocator, "rateW", .{ .float = 7.5 });
    try battery.put(std.testing.allocator, "onBattery", .{ .bool = true });
    try validateEventPayload(std.testing.allocator, "power.battery", .{ .object = battery });

    var profile_item: std.json.ObjectMap = .empty;
    defer profile_item.deinit(std.testing.allocator);
    try profile_item.put(std.testing.allocator, "profile", .{ .string = "balanced" });
    try profile_item.put(std.testing.allocator, "driver", .{ .string = "platform_profile" });

    var profiles: std.json.Array = .init(std.testing.allocator);
    defer profiles.deinit();
    try profiles.append(.{ .object = profile_item });

    var profile: std.json.ObjectMap = .empty;
    defer profile.deinit(std.testing.allocator);
    try profile.put(std.testing.allocator, "active", .{ .string = "balanced" });
    try profile.put(std.testing.allocator, "profiles", .{ .array = profiles });
    try validateEventPayload(std.testing.allocator, "power.profile", .{ .object = profile });

    var args: std.json.ObjectMap = .empty;
    defer args.deinit(std.testing.allocator);
    try args.put(std.testing.allocator, "profile", .{ .string = "power-saver" });
    try validateCommandPayload(std.testing.allocator, "power.profile.set", .{ .object = args });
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

test "schema validates hyprland.dispatch args and reply" {
    var args: std.json.ObjectMap = .empty;
    defer args.deinit(std.testing.allocator);
    try args.put(std.testing.allocator, "dispatcher", .{ .string = "workspace" });
    try args.put(std.testing.allocator, "args", .{ .string = "2" });

    try validateCommandPayload(std.testing.allocator, "hyprland.dispatch", .{ .object = args });

    var reply: std.json.ObjectMap = .empty;
    defer reply.deinit(std.testing.allocator);
    try reply.put(std.testing.allocator, "ok", .{ .bool = true });

    try validateReplyPayload(std.testing.allocator, "hyprland.dispatch", .{ .object = reply });

    // Missing field → InvalidPayload
    var bad: std.json.ObjectMap = .empty;
    defer bad.deinit(std.testing.allocator);
    try bad.put(std.testing.allocator, "dispatcher", .{ .string = "workspace" });
    try std.testing.expectError(
        error.InvalidPayload,
        validateCommandPayload(std.testing.allocator, "hyprland.dispatch", .{ .object = bad }),
    );
}
