const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const dbus = @import("../dbus/dbus.zig");
const types = @import("types.zig");

const log = std.log.scoped(.bluetooth);

const DBUS_PROPERTIES = "org.freedesktop.DBus.Properties";

const BLUEZ_DEST = "org.bluez";
const BLUEZ_ROOT = "/";
const BLUEZ_ADAPTER_IFACE = "org.bluez.Adapter1";
const BLUEZ_DEVICE_IFACE = "org.bluez.Device1";
const BLUEZ_BATTERY_IFACE = "org.bluez.Battery1";

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    system: dbus.Conn,
    added_sub: dbus.SubId = 0,
    removed_sub: dbus.SubId = 0,
    props_sub: dbus.SubId = 0,
};

pub const BluetoothService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !BluetoothService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .system = try dbus.Conn.connect(allocator, .system),
        };
        errdefer ctx.system.deinit();

        try broker.registerCommand("bt.setPowered", .{ .context = ctx, .call = handleSetPowered });
        try broker.registerCommand("bt.scan", .{ .context = ctx, .call = handleScan });
        try broker.registerCommand("bt.connect", .{ .context = ctx, .call = handleConnect });
        try broker.registerCommand("bt.disconnect", .{ .context = ctx, .call = handleDisconnect });
        try broker.registerCommand("bt.pair", .{ .context = ctx, .call = handlePair });
        try broker.registerCommand("bt.remove", .{ .context = ctx, .call = handleRemove });

        ctx.added_sub = ctx.system.objectManagerWatchAdded(BLUEZ_DEST, onObjectManagerChanged, ctx);
        ctx.removed_sub = ctx.system.objectManagerWatchRemoved(BLUEZ_DEST, onObjectManagerChanged, ctx);
        ctx.props_sub = ctx.system.subscribePropertiesChanged(BLUEZ_DEST, null, onPropertiesChanged, ctx);

        refreshAll(ctx);

        return .{ .ctx = ctx };
    }

    pub fn stop(self: *BluetoothService) void {
        if (self.ctx.added_sub != 0) self.ctx.system.signalUnsubscribe(self.ctx.added_sub);
        if (self.ctx.removed_sub != 0) self.ctx.system.signalUnsubscribe(self.ctx.removed_sub);
        if (self.ctx.props_sub != 0) self.ctx.system.signalUnsubscribe(self.ctx.props_sub);
        self.ctx.system.deinit();
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn onObjectManagerChanged(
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
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var snapshot = SnapshotCtx{
        .service = ctx,
        .allocator = a,
        .adapters = .init(a),
        .devices = .init(a),
    };

    ctx.system.objectManagerWalk(BLUEZ_DEST, BLUEZ_ROOT, onManagedObject, &snapshot) catch |err| {
        log.info("BlueZ unavailable: {s}", .{@errorName(err)});
    };

    var adapters_obj: std.json.ObjectMap = .empty;
    adapters_obj.put(a, "adapters", .{ .array = snapshot.adapters }) catch return;
    ctx.broker.publish("bt.adapters", .{ .object = adapters_obj }) catch |err|
        log.warn("publish bt.adapters: {s}", .{@errorName(err)});

    var devices_obj: std.json.ObjectMap = .empty;
    devices_obj.put(a, "devices", .{ .array = snapshot.devices }) catch return;
    ctx.broker.publish("bt.devices", .{ .object = devices_obj }) catch |err|
        log.warn("publish bt.devices: {s}", .{@errorName(err)});
}

const SnapshotCtx = struct {
    service: *ServiceCtx,
    allocator: std.mem.Allocator,
    adapters: std.json.Array,
    devices: std.json.Array,
};

fn onManagedObject(
    object_path: [*c]const u8,
    interface_name: [*c]const u8,
    properties_text: [*c]const u8,
    user: ?*anyopaque,
) callconv(.c) void {
    const snapshot: *SnapshotCtx = @ptrCast(@alignCast(user.?));
    const path = std.mem.span(cString(object_path));
    const iface = std.mem.span(cString(interface_name));
    if (std.mem.eql(u8, iface, BLUEZ_ADAPTER_IFACE)) {
        appendAdapter(snapshot, path, cString(properties_text)) catch |err|
            log.warn("parse BlueZ adapter {s}: {s}", .{ path, @errorName(err) });
    } else if (std.mem.eql(u8, iface, BLUEZ_DEVICE_IFACE)) {
        appendDevice(snapshot, path, cString(properties_text)) catch |err|
            log.warn("parse BlueZ device {s}: {s}", .{ path, @errorName(err) });
    }
}

const AdapterProps = struct {
    address: ?[]u8 = null,
    alias: ?[]u8 = null,
    powered: bool = false,
    discovering: bool = false,
    discoverable: bool = false,
};

fn appendAdapter(snapshot: *SnapshotCtx, path: []const u8, properties_text: [*:0]const u8) !void {
    var props = AdapterProps{};
    var parse_ctx = AdapterParseCtx{ .allocator = snapshot.allocator, .props = &props };
    try dbus.variant.dictIter(properties_text, parseAdapterProperty, &parse_ctx);

    var obj: std.json.ObjectMap = .empty;
    try obj.put(snapshot.allocator, "path", .{ .string = path });
    try obj.put(snapshot.allocator, "address", if (props.address) |v| .{ .string = v } else .null);
    try obj.put(snapshot.allocator, "alias", if (props.alias) |v| .{ .string = v } else .null);
    try obj.put(snapshot.allocator, "powered", .{ .bool = props.powered });
    try obj.put(snapshot.allocator, "discovering", .{ .bool = props.discovering });
    try obj.put(snapshot.allocator, "discoverable", .{ .bool = props.discoverable });
    try snapshot.adapters.append(.{ .object = obj });
}

const AdapterParseCtx = struct {
    allocator: std.mem.Allocator,
    props: *AdapterProps,
};

fn parseAdapterProperty(key: [*c]const u8, value_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *AdapterParseCtx = @ptrCast(@alignCast(ptr.?));
    const name = std.mem.span(cString(key));
    const value = cString(value_text);
    if (std.mem.eql(u8, name, "Address")) {
        ctx.props.address = dbus.variant.getString(ctx.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "Alias")) {
        ctx.props.alias = dbus.variant.getString(ctx.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "Powered")) {
        ctx.props.powered = dbus.variant.getBool(value) catch return;
    } else if (std.mem.eql(u8, name, "Discovering")) {
        ctx.props.discovering = dbus.variant.getBool(value) catch return;
    } else if (std.mem.eql(u8, name, "Discoverable")) {
        ctx.props.discoverable = dbus.variant.getBool(value) catch return;
    }
}

const DeviceProps = struct {
    address: ?[]u8 = null,
    alias: ?[]u8 = null,
    icon: ?[]u8 = null,
    connected: bool = false,
    paired: bool = false,
};

fn appendDevice(snapshot: *SnapshotCtx, path: []const u8, properties_text: [*:0]const u8) !void {
    var props = DeviceProps{};
    var parse_ctx = DeviceParseCtx{ .allocator = snapshot.allocator, .props = &props };
    try dbus.variant.dictIter(properties_text, parseDeviceProperty, &parse_ctx);

    const battery = readBattery(snapshot, path) catch null;

    var obj: std.json.ObjectMap = .empty;
    try obj.put(snapshot.allocator, "path", .{ .string = path });
    try obj.put(snapshot.allocator, "adapter", if (types.parentAdapterPath(path)) |adapter| .{ .string = adapter } else .null);
    try obj.put(snapshot.allocator, "address", if (props.address) |v| .{ .string = v } else .null);
    try obj.put(snapshot.allocator, "alias", if (props.alias) |v| .{ .string = v } else .null);
    try obj.put(snapshot.allocator, "icon", if (props.icon) |v| .{ .string = v } else .null);
    try obj.put(snapshot.allocator, "connected", .{ .bool = props.connected });
    try obj.put(snapshot.allocator, "paired", .{ .bool = props.paired });
    try obj.put(snapshot.allocator, "battery", if (battery) |v| .{ .float = v } else .null);
    try snapshot.devices.append(.{ .object = obj });
}

const DeviceParseCtx = struct {
    allocator: std.mem.Allocator,
    props: *DeviceProps,
};

fn parseDeviceProperty(key: [*c]const u8, value_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *DeviceParseCtx = @ptrCast(@alignCast(ptr.?));
    const name = std.mem.span(cString(key));
    const value = cString(value_text);
    if (std.mem.eql(u8, name, "Address")) {
        ctx.props.address = dbus.variant.getString(ctx.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "Alias")) {
        ctx.props.alias = dbus.variant.getString(ctx.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "Icon")) {
        ctx.props.icon = dbus.variant.getString(ctx.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "Connected")) {
        ctx.props.connected = dbus.variant.getBool(value) catch return;
    } else if (std.mem.eql(u8, name, "Paired")) {
        ctx.props.paired = dbus.variant.getBool(value) catch return;
    }
}

fn readBattery(snapshot: *SnapshotCtx, path: []const u8) !f64 {
    const path_z = try snapshot.allocator.dupeZ(u8, path);
    const prop = try snapshot.service.system.getProperty(BLUEZ_DEST, path_z.ptr, BLUEZ_BATTERY_IFACE, "Percentage");
    defer snapshot.service.system.freeReply(prop);
    return types.normalizeBattery(try dbus.variant.getU8(prop));
}

fn handleSetPowered(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const adapter = payload.object.get("adapter").?.string;
    const powered = payload.object.get("powered").?.bool;
    const args = try propertySetBoolArgs(allocator, BLUEZ_ADAPTER_IFACE, "Powered", powered);
    defer allocator.free(args);
    return setPropertyAndReply(ctx, allocator, adapter, args.ptr);
}

fn handleScan(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const adapter = payload.object.get("adapter").?.string;
    const enabled = payload.object.get("enabled").?.bool;
    const adapter_z = try allocator.dupeZ(u8, adapter);
    defer allocator.free(adapter_z);
    const method = if (enabled) "StartDiscovery" else "StopDiscovery";
    const reply = ctx.system.callSync(BLUEZ_DEST, adapter_z.ptr, BLUEZ_ADAPTER_IFACE, method, null, null, "()") catch |err|
        return okReply(allocator, false, @errorName(err));
    ctx.system.freeReply(reply);
    refreshAll(ctx);
    return okReply(allocator, true, null);
}

fn handleConnect(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    return callDeviceVoid(context, allocator, payload, "Connect");
}

fn handleDisconnect(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    return callDeviceVoid(context, allocator, payload, "Disconnect");
}

fn handlePair(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    return callDeviceVoid(context, allocator, payload, "Pair");
}

fn callDeviceVoid(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value, method: [*:0]const u8) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const device = payload.object.get("device").?.string;
    const device_z = try allocator.dupeZ(u8, device);
    defer allocator.free(device_z);
    const reply = ctx.system.callSync(BLUEZ_DEST, device_z.ptr, BLUEZ_DEVICE_IFACE, method, null, null, "()") catch |err|
        return okReply(allocator, false, @errorName(err));
    ctx.system.freeReply(reply);
    refreshAll(ctx);
    return okReply(allocator, true, null);
}

fn handleRemove(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const device = payload.object.get("device").?.string;
    const adapter = if (payload.object.get("adapter")) |v| switch (v) {
        .string => |s| s,
        else => types.parentAdapterPath(device) orelse "",
    } else types.parentAdapterPath(device) orelse "";
    if (adapter.len == 0) return okReply(allocator, false, "MissingAdapter");

    const adapter_z = try allocator.dupeZ(u8, adapter);
    defer allocator.free(adapter_z);
    const args = try removeDeviceArgs(allocator, device);
    defer allocator.free(args);
    const reply = ctx.system.callSync(BLUEZ_DEST, adapter_z.ptr, BLUEZ_ADAPTER_IFACE, "RemoveDevice", args.ptr, "(o)", "()") catch |err|
        return okReply(allocator, false, @errorName(err));
    ctx.system.freeReply(reply);
    refreshAll(ctx);
    return okReply(allocator, true, null);
}

fn setPropertyAndReply(ctx: *ServiceCtx, allocator: std.mem.Allocator, object_path: []const u8, args: [*:0]const u8) !std.json.Value {
    const path_z = try allocator.dupeZ(u8, object_path);
    defer allocator.free(path_z);
    const reply = ctx.system.callSync(BLUEZ_DEST, path_z.ptr, DBUS_PROPERTIES, "Set", args, "(ssv)", "()") catch |err|
        return okReply(allocator, false, @errorName(err));
    ctx.system.freeReply(reply);
    refreshAll(ctx);
    return okReply(allocator, true, null);
}

fn propertySetBoolArgs(allocator: std.mem.Allocator, interface_name: []const u8, property_name: []const u8, value: bool) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeByte('(');
    try dbus.variant.writeStr(w, interface_name);
    try w.writeAll(", ");
    try dbus.variant.writeStr(w, property_name);
    try w.writeAll(", <");
    try dbus.variant.writeBool(w, value);
    try w.writeAll(">)");
    return out.toOwnedSliceSentinel(0);
}

fn removeDeviceArgs(allocator: std.mem.Allocator, device: []const u8) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeByte('(');
    try dbus.variant.writeObjectPath(w, device);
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

fn cString(ptr: [*c]const u8) [*:0]const u8 {
    return @ptrCast(ptr);
}
