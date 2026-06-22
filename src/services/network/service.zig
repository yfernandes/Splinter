const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const dbus = @import("../dbus/dbus.zig");
const types = @import("types.zig");

const log = std.log.scoped(.network);

const DBUS_PROPERTIES = "org.freedesktop.DBus.Properties";

const NM_DEST = "org.freedesktop.NetworkManager";
const NM_PATH = "/org/freedesktop/NetworkManager";
const NM_IFACE = "org.freedesktop.NetworkManager";
const NM_DEVICE_IFACE = "org.freedesktop.NetworkManager.Device";
const NM_WIRELESS_IFACE = "org.freedesktop.NetworkManager.Device.Wireless";
const NM_AP_IFACE = "org.freedesktop.NetworkManager.AccessPoint";

const ROOT_PATH = "/";

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    system: dbus.Conn,
    nm_signal_sub: dbus.SubId = 0,
    props_sub: dbus.SubId = 0,
};

pub const NetworkService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !NetworkService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .system = try dbus.Conn.connect(allocator, .system),
        };
        errdefer ctx.system.deinit();

        try broker.registerCommand("network.scan", .{ .context = ctx, .call = handleScan });
        try broker.registerCommand("network.connect", .{ .context = ctx, .call = handleConnect });
        try broker.registerCommand("network.disconnect", .{ .context = ctx, .call = handleDisconnect });

        ctx.nm_signal_sub = ctx.system.signalSubscribe(
            NM_DEST,
            NM_IFACE,
            null,
            NM_PATH,
            onNetworkManagerSignal,
            ctx,
        );
        ctx.props_sub = ctx.system.subscribePropertiesChanged(
            NM_DEST,
            null,
            onPropertiesChanged,
            ctx,
        );

        refreshAll(ctx);

        return .{ .ctx = ctx };
    }

    pub fn stop(self: *NetworkService) void {
        if (self.ctx.nm_signal_sub != 0) self.ctx.system.signalUnsubscribe(self.ctx.nm_signal_sub);
        if (self.ctx.props_sub != 0) self.ctx.system.signalUnsubscribe(self.ctx.props_sub);
        self.ctx.system.deinit();
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn onNetworkManagerSignal(
    sender: [*c]const u8,
    object_path: [*c]const u8,
    interface_name: [*c]const u8,
    signal_name: [*c]const u8,
    body_text: [*c]const u8,
    user: ?*anyopaque,
) callconv(.c) void {
    _ = sender;
    _ = object_path;
    _ = interface_name;
    _ = signal_name;
    _ = body_text;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    refreshAll(ctx);
}

fn onPropertiesChanged(
    sender: [*c]const u8,
    object_path: [*c]const u8,
    interface_name: [*c]const u8,
    signal_name: [*c]const u8,
    body_text: [*c]const u8,
    user: ?*anyopaque,
) callconv(.c) void {
    _ = sender;
    _ = object_path;
    _ = interface_name;
    _ = signal_name;
    _ = body_text;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    refreshAll(ctx);
}

fn refreshAll(ctx: *ServiceCtx) void {
    publishState(ctx) catch |err| log.warn("publish network.state: {s}", .{@errorName(err)});
    publishDevicesAndAps(ctx) catch |err| log.warn("publish network snapshots: {s}", .{@errorName(err)});
}

fn publishState(ctx: *ServiceCtx) !void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const props = ctx.system.getAllProperties(NM_DEST, NM_PATH, NM_IFACE) catch |err| {
        log.info("NetworkManager unavailable: {s}", .{@errorName(err)});
        var absent: std.json.ObjectMap = .empty;
        try absent.put(a, "available", .{ .bool = false });
        try absent.put(a, "state", .null);
        try absent.put(a, "connectivity", .null);
        try ctx.broker.publish("network.state", .{ .object = absent });
        return;
    };
    defer ctx.system.freeReply(props);

    var parse_ctx = StateParseCtx{};
    try dbus.variant.dictIter(props, parseStateProperty, &parse_ctx);

    var obj: std.json.ObjectMap = .empty;
    try obj.put(a, "available", .{ .bool = true });
    try obj.put(a, "state", if (parse_ctx.state) |v| .{ .integer = v } else .null);
    try obj.put(a, "connectivity", if (parse_ctx.connectivity) |v| .{ .integer = v } else .null);

    try ctx.broker.publish("network.state", .{ .object = obj });
}

const StateParseCtx = struct {
    state: ?i64 = null,
    connectivity: ?i64 = null,
};

fn parseStateProperty(key: [*c]const u8, value_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *StateParseCtx = @ptrCast(@alignCast(ptr.?));
    const name = std.mem.span(cString(key));
    const value = cString(value_text);
    if (std.mem.eql(u8, name, "State")) {
        ctx.state = dbus.variant.getU32(value) catch return;
    } else if (std.mem.eql(u8, name, "Connectivity")) {
        ctx.connectivity = dbus.variant.getU32(value) catch return;
    }
}

fn publishDevicesAndAps(ctx: *ServiceCtx) !void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var snapshot = SnapshotCtx{
        .service = ctx,
        .allocator = a,
        .devices = .init(a),
        .aps = .init(a),
    };

    const reply = try ctx.system.callSync(
        NM_DEST,
        NM_PATH,
        NM_IFACE,
        "GetAllDevices",
        null,
        null,
        "(ao)",
    );
    defer ctx.system.freeReply(reply);

    const paths_text = try dbus.variant.tupleGet(a, reply, 0);
    try dbus.variant.arrayIter(paths_text.ptr, parseDevicePath, &snapshot);

    var devices_obj: std.json.ObjectMap = .empty;
    try devices_obj.put(a, "devices", .{ .array = snapshot.devices });
    try ctx.broker.publish("network.devices", .{ .object = devices_obj });

    var aps_obj: std.json.ObjectMap = .empty;
    try aps_obj.put(a, "accessPoints", .{ .array = snapshot.aps });
    try ctx.broker.publish("network.wifi.aps", .{ .object = aps_obj });
}

const SnapshotCtx = struct {
    service: *ServiceCtx,
    allocator: std.mem.Allocator,
    devices: std.json.Array,
    aps: std.json.Array,
};

fn parseDevicePath(elem_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const snapshot: *SnapshotCtx = @ptrCast(@alignCast(ptr.?));
    const path = dbus.variant.getString(snapshot.allocator, cString(elem_text)) catch return;
    parseDevice(snapshot, path) catch |err|
        log.warn("parse NetworkManager device {s}: {s}", .{ path, @errorName(err) });
}

const DeviceProps = struct {
    allocator: std.mem.Allocator,
    interface: ?[]u8 = null,
    device_type: u32 = 0,
    state: ?u32 = null,
};

fn parseDevice(snapshot: *SnapshotCtx, path: []const u8) !void {
    const path_z = try snapshot.allocator.dupeZ(u8, path);
    const props = snapshot.service.system.getAllProperties(NM_DEST, path_z.ptr, NM_DEVICE_IFACE) catch return;
    defer snapshot.service.system.freeReply(props);

    var device = DeviceProps{ .allocator = snapshot.allocator };
    try dbus.variant.dictIter(props, parseDeviceProperty, &device);

    const kind = types.deviceKind(device.device_type) orelse return;
    var obj: std.json.ObjectMap = .empty;
    try obj.put(snapshot.allocator, "path", .{ .string = path });
    try obj.put(snapshot.allocator, "kind", .{ .string = kind });
    try obj.put(snapshot.allocator, "interface", if (device.interface) |iface| .{ .string = iface } else .null);
    try obj.put(snapshot.allocator, "state", if (device.state) |state| .{ .integer = state } else .null);
    try snapshot.devices.append(.{ .object = obj });

    if (device.device_type == types.DEVICE_TYPE_WIFI) {
        parseWifiAps(snapshot, path, path_z.ptr) catch |err|
            log.warn("parse NetworkManager wifi APs {s}: {s}", .{ path, @errorName(err) });
    }
}

fn parseDeviceProperty(key: [*c]const u8, value_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const device: *DeviceProps = @ptrCast(@alignCast(ptr.?));
    const name = std.mem.span(cString(key));
    const value = cString(value_text);
    if (std.mem.eql(u8, name, "Interface")) {
        device.interface = dbus.variant.getString(device.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "DeviceType")) {
        device.device_type = dbus.variant.getU32(value) catch return;
    } else if (std.mem.eql(u8, name, "State")) {
        device.state = dbus.variant.getU32(value) catch return;
    }
}

fn parseWifiAps(snapshot: *SnapshotCtx, device_path: []const u8, device_path_z: [*:0]const u8) !void {
    const active_ap = readActiveAccessPoint(snapshot, device_path_z) catch null;

    const reply = try snapshot.service.system.callSync(
        NM_DEST,
        device_path_z,
        NM_WIRELESS_IFACE,
        "GetAllAccessPoints",
        null,
        null,
        "(ao)",
    );
    defer snapshot.service.system.freeReply(reply);

    const aps_text = try dbus.variant.tupleGet(snapshot.allocator, reply, 0);
    var ctx = ApListCtx{
        .snapshot = snapshot,
        .device_path = device_path,
        .active_ap = active_ap,
    };
    try dbus.variant.arrayIter(aps_text.ptr, parseApPath, &ctx);
}

fn readActiveAccessPoint(snapshot: *SnapshotCtx, device_path_z: [*:0]const u8) ![]u8 {
    const prop = try snapshot.service.system.getProperty(NM_DEST, device_path_z, NM_WIRELESS_IFACE, "ActiveAccessPoint");
    defer snapshot.service.system.freeReply(prop);
    return try dbus.variant.getString(snapshot.allocator, prop);
}

const ApListCtx = struct {
    snapshot: *SnapshotCtx,
    device_path: []const u8,
    active_ap: ?[]const u8,
};

fn parseApPath(elem_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *ApListCtx = @ptrCast(@alignCast(ptr.?));
    const path = dbus.variant.getString(ctx.snapshot.allocator, cString(elem_text)) catch return;
    parseAccessPoint(ctx, path) catch |err|
        log.warn("parse NetworkManager AP {s}: {s}", .{ path, @errorName(err) });
}

const ApProps = struct {
    ssid: []u8 = "",
    strength: u8 = 0,
    flags: u32 = 0,
    wpa_flags: u32 = 0,
    rsn_flags: u32 = 0,
    bssid: ?[]u8 = null,
};

fn parseAccessPoint(ctx: *ApListCtx, path: []const u8) !void {
    const path_z = try ctx.snapshot.allocator.dupeZ(u8, path);
    const props = ctx.snapshot.service.system.getAllProperties(NM_DEST, path_z.ptr, NM_AP_IFACE) catch return;
    defer ctx.snapshot.service.system.freeReply(props);

    var ap = ApProps{};
    var parse_ctx = ApPropsParseCtx{ .allocator = ctx.snapshot.allocator, .props = &ap };
    try dbus.variant.dictIter(props, parseApProperty, &parse_ctx);

    const security = types.classifyApSecurity(ap.flags, ap.wpa_flags, ap.rsn_flags);
    const active = if (ctx.active_ap) |active_path| std.mem.eql(u8, active_path, path) else false;

    var obj: std.json.ObjectMap = .empty;
    try obj.put(ctx.snapshot.allocator, "path", .{ .string = path });
    try obj.put(ctx.snapshot.allocator, "device", .{ .string = ctx.device_path });
    try obj.put(ctx.snapshot.allocator, "ssid", .{ .string = ap.ssid });
    try obj.put(ctx.snapshot.allocator, "strength", .{ .integer = ap.strength });
    try obj.put(ctx.snapshot.allocator, "security", .{ .string = security.jsonName() });
    try obj.put(ctx.snapshot.allocator, "bssid", if (ap.bssid) |bssid| .{ .string = bssid } else .null);
    try obj.put(ctx.snapshot.allocator, "active", .{ .bool = active });
    try ctx.snapshot.aps.append(.{ .object = obj });
}

const ApPropsParseCtx = struct {
    allocator: std.mem.Allocator,
    props: *ApProps,
};

fn parseApProperty(key: [*c]const u8, value_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *ApPropsParseCtx = @ptrCast(@alignCast(ptr.?));
    const name = std.mem.span(cString(key));
    const value = cString(value_text);
    if (std.mem.eql(u8, name, "Ssid")) {
        ctx.props.ssid = decodeSsid(ctx.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "Strength")) {
        ctx.props.strength = dbus.variant.getU8(value) catch return;
    } else if (std.mem.eql(u8, name, "Flags")) {
        ctx.props.flags = dbus.variant.getU32(value) catch return;
    } else if (std.mem.eql(u8, name, "WpaFlags")) {
        ctx.props.wpa_flags = dbus.variant.getU32(value) catch return;
    } else if (std.mem.eql(u8, name, "RsnFlags")) {
        ctx.props.rsn_flags = dbus.variant.getU32(value) catch return;
    } else if (std.mem.eql(u8, name, "HwAddress")) {
        ctx.props.bssid = dbus.variant.getString(ctx.allocator, value) catch return;
    }
}

fn decodeSsid(allocator: std.mem.Allocator, array_text: [*:0]const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var ctx = ByteArrayCtx{ .allocator = allocator, .bytes = &out };
    try dbus.variant.arrayIter(array_text, collectByte, &ctx);
    const bytes = try out.toOwnedSlice(allocator);
    if (std.unicode.utf8ValidateSlice(bytes)) return bytes;
    for (bytes) |*b| {
        if (b.* < 0x20 or b.* == 0x7f) b.* = '?';
    }
    return bytes;
}

const ByteArrayCtx = struct {
    allocator: std.mem.Allocator,
    bytes: *std.ArrayList(u8),
};

fn collectByte(elem_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *ByteArrayCtx = @ptrCast(@alignCast(ptr.?));
    const b = dbus.variant.getU8(cString(elem_text)) catch return;
    ctx.bytes.append(ctx.allocator, b) catch return;
}

fn handleScan(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    if (payload.object.get("device")) |device_value| {
        if (device_value != .null) {
            try requestScan(ctx, device_value.string);
            refreshAll(ctx);
            return okReply(allocator, true, null);
        }
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const wifi_devices = try listWifiDevices(ctx, a);
    for (wifi_devices.items) |device| requestScan(ctx, device) catch |err|
        log.warn("request scan {s}: {s}", .{ device, @errorName(err) });
    refreshAll(ctx);
    return okReply(allocator, true, null);
}

fn requestScan(ctx: *ServiceCtx, device_path: []const u8) !void {
    const path_z = try ctx.allocator.dupeZ(u8, device_path);
    defer ctx.allocator.free(path_z);
    const reply = try ctx.system.callSync(NM_DEST, path_z.ptr, NM_WIRELESS_IFACE, "RequestScan", "({})", "(a{sv})", "()");
    ctx.system.freeReply(reply);
}

fn listWifiDevices(ctx: *ServiceCtx, allocator: std.mem.Allocator) !std.ArrayList([]u8) {
    var list: std.ArrayList([]u8) = .empty;
    const reply = try ctx.system.callSync(NM_DEST, NM_PATH, NM_IFACE, "GetAllDevices", null, null, "(ao)");
    defer ctx.system.freeReply(reply);
    const paths_text = try dbus.variant.tupleGet(allocator, reply, 0);
    var collect = WifiDeviceCollectCtx{ .service = ctx, .allocator = allocator, .list = &list };
    try dbus.variant.arrayIter(paths_text.ptr, collectWifiDevice, &collect);
    return list;
}

const WifiDeviceCollectCtx = struct {
    service: *ServiceCtx,
    allocator: std.mem.Allocator,
    list: *std.ArrayList([]u8),
};

fn collectWifiDevice(elem_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *WifiDeviceCollectCtx = @ptrCast(@alignCast(ptr.?));
    const path = dbus.variant.getString(ctx.allocator, cString(elem_text)) catch return;
    const path_z = ctx.allocator.dupeZ(u8, path) catch return;
    const prop = ctx.service.system.getProperty(NM_DEST, path_z.ptr, NM_DEVICE_IFACE, "DeviceType") catch return;
    defer ctx.service.system.freeReply(prop);
    if ((dbus.variant.getU32(prop) catch return) == types.DEVICE_TYPE_WIFI) {
        ctx.list.append(ctx.allocator, path) catch return;
    }
}

fn handleDisconnect(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const device = payload.object.get("device").?.string;
    const path_z = try allocator.dupeZ(u8, device);
    defer allocator.free(path_z);
    const reply = ctx.system.callSync(NM_DEST, path_z.ptr, NM_DEVICE_IFACE, "Disconnect", null, null, "()") catch |err|
        return okReply(allocator, false, @errorName(err));
    ctx.system.freeReply(reply);
    refreshAll(ctx);
    return okReply(allocator, true, null);
}

fn handleConnect(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const obj = payload.object;
    const device = obj.get("device").?.string;
    const ap = nullableString(obj.get("accessPoint"));
    const connection = nullableString(obj.get("connection"));
    const ssid = nullableString(obj.get("ssid"));
    const psk = nullableString(obj.get("psk"));

    const device_z = try allocator.dupeZ(u8, device);
    defer allocator.free(device_z);
    const specific = ap orelse ROOT_PATH;

    if (connection) |conn_path| {
        const args = try activateConnectionArgs(allocator, conn_path, device, specific);
        defer allocator.free(args);
        const reply = ctx.system.callSync(NM_DEST, NM_PATH, NM_IFACE, "ActivateConnection", args.ptr, "(ooo)", "(o)") catch |err|
            return okReply(allocator, false, @errorName(err));
        ctx.system.freeReply(reply);
    } else {
        const new_ssid = ssid orelse return okReply(allocator, false, "MissingSsid");
        const args = try addAndActivateArgs(allocator, new_ssid, psk, device, specific);
        defer allocator.free(args);
        const reply = ctx.system.callSync(NM_DEST, NM_PATH, NM_IFACE, "AddAndActivateConnection", args.ptr, "(a{sa{sv}}oo)", "(oo)") catch |err|
            return okReply(allocator, false, @errorName(err));
        ctx.system.freeReply(reply);
    }

    refreshAll(ctx);
    return okReply(allocator, true, null);
}

fn activateConnectionArgs(allocator: std.mem.Allocator, connection: []const u8, device: []const u8, specific: []const u8) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeByte('(');
    try dbus.variant.writeObjectPath(w, connection);
    try w.writeAll(", ");
    try dbus.variant.writeObjectPath(w, device);
    try w.writeAll(", ");
    try dbus.variant.writeObjectPath(w, specific);
    try w.writeByte(')');
    return out.toOwnedSliceSentinel(0);
}

fn addAndActivateArgs(allocator: std.mem.Allocator, ssid: []const u8, psk: ?[]const u8, device: []const u8, specific: []const u8) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeAll("({'connection': {'id': <");
    try dbus.variant.writeStr(w, ssid);
    try w.writeAll(">, 'type': <'802-11-wireless'>}, '802-11-wireless': {'ssid': <");
    try dbus.variant.writeByteArray(w, ssid);
    try w.writeAll(">}, ");
    if (psk) |secret| {
        try w.writeAll("'802-11-wireless-security': {'key-mgmt': <'wpa-psk'>, 'psk': <");
        try dbus.variant.writeStr(w, secret);
        try w.writeAll(">}, ");
    }
    try w.writeAll("'ipv4': {'method': <'auto'>}, 'ipv6': {'method': <'auto'>}}, ");
    try dbus.variant.writeObjectPath(w, device);
    try w.writeAll(", ");
    try dbus.variant.writeObjectPath(w, specific);
    try w.writeByte(')');
    return out.toOwnedSliceSentinel(0);
}

fn okReply(allocator: std.mem.Allocator, ok: bool, message: ?[]const u8) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    errdefer obj.deinit(allocator);
    try obj.put(allocator, try allocator.dupe(u8, "ok"), .{ .bool = ok });
    try obj.put(allocator, try allocator.dupe(u8, "error"), if (message) |msg| .{ .string = try allocator.dupe(u8, msg) } else .null);
    return .{ .object = obj };
}

fn nullableString(value: ?std.json.Value) ?[]const u8 {
    const v = value orelse return null;
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

fn cString(ptr: [*c]const u8) [*:0]const u8 {
    return @ptrCast(ptr);
}
