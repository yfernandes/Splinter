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

// ---- Network payloads ----

pub const NetworkDeviceItem = struct {
    path: []const u8,
    kind: []const u8,
    interface: ?[]const u8,
    state: ?i64,
};

pub const NetworkDeviceList = struct {
    devices: []const NetworkDeviceItem,
};

pub const NetworkWifiApItem = struct {
    path: []const u8,
    device: []const u8,
    ssid: []const u8,
    strength: u8,
    security: []const u8,
    bssid: ?[]const u8,
    active: bool,
};

pub const NetworkWifiApList = struct {
    accessPoints: []const NetworkWifiApItem,
};

pub const NetworkState = struct {
    available: bool,
    state: ?i64,
    connectivity: ?i64,
};

// ---- Bluetooth payloads ----

pub const BluetoothAdapterItem = struct {
    path: []const u8,
    address: ?[]const u8,
    alias: ?[]const u8,
    powered: bool,
    discovering: bool,
    discoverable: bool,
};

pub const BluetoothAdapterList = struct {
    adapters: []const BluetoothAdapterItem,
};

pub const BluetoothDeviceItem = struct {
    path: []const u8,
    adapter: ?[]const u8,
    address: ?[]const u8,
    alias: ?[]const u8,
    icon: ?[]const u8,
    connected: bool,
    paired: bool,
    battery: ?f64,
};

pub const BluetoothDeviceList = struct {
    devices: []const BluetoothDeviceItem,
};

// ---- Desktop integration payloads ----

pub const NotificationImage = struct {
    kind: []const u8,
    value: []const u8,
    width: ?i64 = null,
    height: ?i64 = null,
    rowstride: ?i64 = null,
    hasAlpha: ?bool = null,
};

pub const NotificationAction = struct {
    key: []const u8,
    label: []const u8,
};

pub const NotificationPosted = struct {
    id: u32,
    appName: []const u8,
    appIcon: []const u8,
    summary: []const u8,
    body: []const u8,
    actions: []const NotificationAction,
    image: ?NotificationImage,
    expireTimeoutMs: i64,
};

pub const NotificationClosed = struct {
    id: u32,
    reason: []const u8,
};

pub const TrayIcon = struct {
    kind: []const u8,
    value: []const u8,
    width: ?i64 = null,
    height: ?i64 = null,
};

pub const TrayItem = struct {
    id: []const u8,
    busName: []const u8,
    objectPath: []const u8,
    title: ?[]const u8,
    status: ?[]const u8,
    icon: ?TrayIcon,
    tooltip: ?[]const u8,
};

pub const TrayItemList = struct {
    items: []const TrayItem,
};

pub const TrayMenuItem = struct {
    id: i64,
    parentId: ?i64,
    label: []const u8,
    enabled: bool,
    visible: bool,
};

pub const TrayMenu = struct {
    id: []const u8,
    items: []const TrayMenuItem,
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
    /// Full Lua dispatch expression, e.g. `hl.dsp.focus({ workspace = "3" })`.
    cmd: []const u8,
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

// ---- Network commands ----

pub const NetworkScanArgs = struct {
    device: ?[]const u8 = null,
};

pub const NetworkCommandReply = struct {
    ok: bool,
    @"error": ?[]const u8,
};

pub const NetworkConnectArgs = struct {
    device: []const u8,
    ssid: ?[]const u8 = null,
    accessPoint: ?[]const u8 = null,
    connection: ?[]const u8 = null,
    psk: ?[]const u8 = null,
};

pub const NetworkDisconnectArgs = struct {
    device: []const u8,
};

// ---- Bluetooth commands ----

pub const BluetoothSetPoweredArgs = struct {
    adapter: []const u8,
    powered: bool,
};

pub const BluetoothScanArgs = struct {
    adapter: []const u8,
    enabled: bool,
};

pub const BluetoothDeviceArgs = struct {
    device: []const u8,
};

pub const BluetoothRemoveArgs = struct {
    device: []const u8,
    adapter: ?[]const u8 = null,
};

pub const BluetoothCommandReply = struct {
    ok: bool,
    @"error": ?[]const u8,
};



// ---- Surface commands (M12-T02) ----

pub const ShellSurfaceSetExclusiveZoneArgs = struct {
    name: []const u8,
    zone: i64,
};

pub const ShellSurfaceSetExclusiveZoneReply = struct {
    ok: bool,
};

// Claim (or release) an exclusive zone from a screen edge by creating/destroying
// a thin invisible strut window. The caller's surface continues to render
// full-screen; the strut is independent. edge: "left"|"right"|"top"|"bottom".
// pixels=0 releases all struts for that edge.
pub const ShellSurfaceClaimEdgeArgs = struct {
    edge: []const u8,
    pixels: i64 = 0,
};

pub const ShellSurfaceClaimEdgeReply = struct {
    ok: bool,
};


// ---- Popup commands (M12-T01) ----

pub const ShellPopupOpenArgs = struct {
    url: ?[]const u8 = null,
    width: ?i64 = null,
    height: ?i64 = null,
};

pub const ShellPopupCloseArgs = struct {};

pub const ShellPopupReply = struct {
    ok: bool,
};

// ---- Auth payloads (M09-T01) ----

pub const AuthBeginArgs = struct {
    service: ?[]const u8 = null,
    user: ?[]const u8 = null,
};

pub const AuthBeginReply = struct {
    ok: bool,
    conversationId: ?[]const u8,
    @"error": ?[]const u8,
};

pub const AuthRespondArgs = struct {
    conversationId: []const u8,
    promptId: u32,
    response: ?[]const u8,
};

pub const AuthRespondReply = struct {
    ok: bool,
    @"error": ?[]const u8,
};

pub const AuthCancelArgs = struct {
    conversationId: []const u8,
};

pub const AuthCancelReply = struct {
    ok: bool,
};

pub const AuthPromptStyle = enum { echo_off, echo_on, error_msg, text_info };

pub const AuthPromptEvent = struct {
    conversationId: []const u8,
    promptId: u32,
    style: AuthPromptStyle,
    message: []const u8,
};

pub const AuthResultEvent = struct {
    conversationId: []const u8,
    ok: bool,
    reason: ?[]const u8,
};

// ---- Session lock payloads ----

pub const SessionLockState = struct {
    locked: bool,
};

pub const SessionLockArgs = struct {};

pub const SessionLockReply = struct {
    ok: bool,
    @"error": ?[]const u8,
};

pub const SessionUnlockArgs = struct {};

pub const SessionUnlockReply = struct {
    ok: bool,
    @"error": ?[]const u8,
};

// ---- Idle and foreign-toplevel payloads ----

pub const IdleState = struct {
    idle: bool,
    timeoutMs: u32,
};

pub const ToplevelItem = struct {
    id: u32,
    title: []const u8,
    appId: []const u8,
    minimized: bool,
    maximized: bool,
    activated: bool,
    fullscreen: bool,
    parentId: u32,
};

pub const ToplevelList = struct {
    toplevels: []const ToplevelItem,
};

pub const ToplevelIdArgs = struct {
    id: u32,
};

pub const ToplevelSetMaximizedArgs = struct {
    id: u32,
    maximized: bool,
};

pub const ToplevelCommandReply = struct {
    ok: bool,
    @"error": ?[]const u8,
};

// ---- Desktop integration commands ----

pub const NotificationInvokeArgs = struct {
    id: u32,
    action: []const u8,
};

pub const NotificationCloseArgs = struct {
    id: u32,
};

pub const NotificationCommandReply = struct {
    ok: bool,
    @"error": ?[]const u8,
};

pub const TrayActivateArgs = struct {
    id: []const u8,
    x: i64 = 0,
    y: i64 = 0,
    secondary: bool = false,
};

pub const TrayMenuOpenArgs = struct {
    id: []const u8,
};

pub const TrayMenuClickArgs = struct {
    id: []const u8,
    itemId: i64,
};

pub const TrayCommandReply = struct {
    ok: bool,
    @"error": ?[]const u8,
};

// ---- Greetd greeter payloads (M09-T03) ----

pub const GreetdPhase = enum { idle, creating, prompting, responding, ready, done };

pub const GreetdState = struct {
    phase: GreetdPhase,
    username: ?[]const u8 = null,
    message: ?[]const u8 = null,
    messageType: ?[]const u8 = null,
    errorType: ?[]const u8 = null,
};

pub const GreetdAuthenticateArgs = struct { username: []const u8 };
pub const GreetdRespondArgs = struct { response: ?[]const u8 = null };
pub const GreetdStartArgs = struct { cmd: []const []const u8, env: []const []const u8 };
pub const GreetdCancelArgs = struct {};
pub const GreetdCommandReply = struct { ok: bool, @"error": ?[]const u8 = null };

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
    .{ .channel = "network.devices", .payload = NetworkDeviceList },
    .{ .channel = "network.wifi.aps", .payload = NetworkWifiApList },
    .{ .channel = "network.state", .payload = NetworkState },
    .{ .channel = "bt.adapters", .payload = BluetoothAdapterList },
    .{ .channel = "bt.devices", .payload = BluetoothDeviceList },
    .{ .channel = "notifications.posted", .payload = NotificationPosted },
    .{ .channel = "notifications.closed", .payload = NotificationClosed },
    .{ .channel = "tray.items", .payload = TrayItemList },
    .{ .channel = "tray.menu", .payload = TrayMenu },
    .{ .channel = "audio.sinks",    .payload = AudioNodeList },
    .{ .channel = "audio.sources",  .payload = AudioNodeList },
    .{ .channel = "audio.default",  .payload = AudioDefault },
    .{ .channel = "media.players",  .payload = MediaPlayerList },
    .{ .channel = "media.active",   .payload = MediaActivePlayer },
    .{ .channel = "auth.prompt",    .payload = AuthPromptEvent },
    .{ .channel = "auth.result",    .payload = AuthResultEvent },
    .{ .channel = "session.state",  .payload = SessionLockState },
    .{ .channel = "idle.state",     .payload = IdleState },
    .{ .channel = "toplevels.list", .payload = ToplevelList },
    .{ .channel = "greetd.state",  .payload = GreetdState },
};

pub const commands = [_]Command{
    .{ .channel = "hyprland.focus", .args = HyprlandFocusArgs, .reply = HyprlandFocusReply },
    .{ .channel = "hyprland.dispatch", .args = HyprlandDispatchArgs, .reply = HyprlandDispatchReply },
    .{ .channel = "brightness.set", .args = BrightnessSetArgs, .reply = BrightnessSetReply },
    .{ .channel = "power.profile.set",  .args = PowerProfileSetArgs,  .reply = PowerProfileSetReply },
    .{ .channel = "network.scan",       .args = NetworkScanArgs,      .reply = NetworkCommandReply },
    .{ .channel = "network.connect",    .args = NetworkConnectArgs,   .reply = NetworkCommandReply },
    .{ .channel = "network.disconnect", .args = NetworkDisconnectArgs, .reply = NetworkCommandReply },
    .{ .channel = "bt.setPowered",      .args = BluetoothSetPoweredArgs, .reply = BluetoothCommandReply },
    .{ .channel = "bt.scan",            .args = BluetoothScanArgs,       .reply = BluetoothCommandReply },
    .{ .channel = "bt.connect",         .args = BluetoothDeviceArgs,     .reply = BluetoothCommandReply },
    .{ .channel = "bt.disconnect",      .args = BluetoothDeviceArgs,     .reply = BluetoothCommandReply },
    .{ .channel = "bt.pair",            .args = BluetoothDeviceArgs,     .reply = BluetoothCommandReply },
    .{ .channel = "bt.remove",          .args = BluetoothRemoveArgs,     .reply = BluetoothCommandReply },
    .{ .channel = "notifications.invoke", .args = NotificationInvokeArgs, .reply = NotificationCommandReply },
    .{ .channel = "notifications.close",  .args = NotificationCloseArgs,  .reply = NotificationCommandReply },
    .{ .channel = "tray.activate",      .args = TrayActivateArgs,       .reply = TrayCommandReply },
    .{ .channel = "tray.menu.open",     .args = TrayMenuOpenArgs,       .reply = TrayCommandReply },
    .{ .channel = "tray.menu.click",    .args = TrayMenuClickArgs,      .reply = TrayCommandReply },
    .{ .channel = "audio.setVolume",    .args = AudioSetVolumeArgs,   .reply = AudioSetVolumeReply },
    .{ .channel = "audio.setMute",      .args = AudioSetMuteArgs,     .reply = AudioSetMuteReply },
    .{ .channel = "audio.setDefault",   .args = AudioSetDefaultArgs,  .reply = AudioSetDefaultReply },
    .{ .channel = "media.playpause",    .args = MediaTransportArgs,   .reply = MediaTransportReply },
    .{ .channel = "media.next",         .args = MediaTransportArgs,   .reply = MediaTransportReply },
    .{ .channel = "media.previous",     .args = MediaTransportArgs,   .reply = MediaTransportReply },
    .{ .channel = "media.seek",         .args = MediaSeekArgs,        .reply = MediaTransportReply },
    .{ .channel = "media.setActive",    .args = MediaSetActiveArgs,   .reply = MediaTransportReply },
    .{ .channel = "auth.begin",   .args = AuthBeginArgs,   .reply = AuthBeginReply },
    .{ .channel = "auth.respond", .args = AuthRespondArgs, .reply = AuthRespondReply },
    .{ .channel = "auth.cancel",  .args = AuthCancelArgs,  .reply = AuthCancelReply },
    .{ .channel = "session.lock",           .args = SessionLockArgs,          .reply = SessionLockReply },
    .{ .channel = "session.unlock",         .args = SessionUnlockArgs,        .reply = SessionUnlockReply },
    .{ .channel = "toplevels.activate",     .args = ToplevelIdArgs,           .reply = ToplevelCommandReply },
    .{ .channel = "toplevels.close",        .args = ToplevelIdArgs,           .reply = ToplevelCommandReply },
    .{ .channel = "toplevels.setMaximized", .args = ToplevelSetMaximizedArgs, .reply = ToplevelCommandReply },
    .{ .channel = "shell.surface.setExclusiveZone", .args = ShellSurfaceSetExclusiveZoneArgs, .reply = ShellSurfaceSetExclusiveZoneReply },
    .{ .channel = "shell.surface.claimEdge",        .args = ShellSurfaceClaimEdgeArgs,        .reply = ShellSurfaceClaimEdgeReply },
    .{ .channel = "shell.popup.open",   .args = ShellPopupOpenArgs,   .reply = ShellPopupReply },
    .{ .channel = "shell.popup.close",  .args = ShellPopupCloseArgs,  .reply = ShellPopupReply },
    .{ .channel = "shell.popup.toggle", .args = ShellPopupCloseArgs,  .reply = ShellPopupReply },
    .{ .channel = "greetd.authenticate", .args = GreetdAuthenticateArgs, .reply = GreetdCommandReply },
    .{ .channel = "greetd.respond",      .args = GreetdRespondArgs,      .reply = GreetdCommandReply },
    .{ .channel = "greetd.start",        .args = GreetdStartArgs,        .reply = GreetdCommandReply },
    .{ .channel = "greetd.cancel",       .args = GreetdCancelArgs,       .reply = GreetdCommandReply },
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
