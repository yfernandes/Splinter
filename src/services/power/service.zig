const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const dbus = @import("../dbus/dbus.zig");
const types = @import("types.zig");

const log = std.log.scoped(.power);

const DBUS_PROPERTIES = "org.freedesktop.DBus.Properties";

const UPOWER_DEST = "org.freedesktop.UPower";
const UPOWER_PATH = "/org/freedesktop/UPower";
const UPOWER_IFACE = "org.freedesktop.UPower";
const UPOWER_DEVICE_IFACE = "org.freedesktop.UPower.Device";

const PPD_DEST = "org.freedesktop.UPower.PowerProfiles";
const PPD_PATH = "/org/freedesktop/UPower/PowerProfiles";
const PPD_IFACE = "org.freedesktop.UPower.PowerProfiles";

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    system: dbus.Conn,
    display_path: ?[:0]u8 = null,
    upower_sub: dbus.SubId = 0,
    display_sub: dbus.SubId = 0,
    profiles_sub: dbus.SubId = 0,
};

pub const PowerService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !PowerService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .system = try dbus.Conn.connect(allocator, .system),
        };
        errdefer ctx.system.deinit();

        try broker.registerCommand("power.profile.set", .{
            .context = ctx,
            .call = handleProfileSet,
        });

        ctx.upower_sub = ctx.system.subscribePropertiesChanged(
            UPOWER_DEST,
            UPOWER_PATH,
            onUPowerPropertiesChanged,
            ctx,
        );
        ctx.profiles_sub = ctx.system.subscribePropertiesChanged(
            PPD_DEST,
            PPD_PATH,
            onProfilePropertiesChanged,
            ctx,
        );

        refreshBattery(ctx);
        refreshProfile(ctx);

        return .{ .ctx = ctx };
    }

    pub fn stop(self: *PowerService) void {
        if (self.ctx.upower_sub != 0) self.ctx.system.signalUnsubscribe(self.ctx.upower_sub);
        if (self.ctx.display_sub != 0) self.ctx.system.signalUnsubscribe(self.ctx.display_sub);
        if (self.ctx.profiles_sub != 0) self.ctx.system.signalUnsubscribe(self.ctx.profiles_sub);
        if (self.ctx.display_path) |path| self.ctx.allocator.free(path);
        self.ctx.system.deinit();
        self.ctx.allocator.destroy(self.ctx);
    }
};

fn onUPowerPropertiesChanged(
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
    refreshBattery(ctx);
}

fn onDisplayPropertiesChanged(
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
    refreshBattery(ctx);
}

fn onProfilePropertiesChanged(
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
    refreshProfile(ctx);
}

fn refreshBattery(ctx: *ServiceCtx) void {
    const on_battery = readUPowerOnBattery(ctx) catch |err| {
        log.info("UPower unavailable: {s}", .{@errorName(err)});
        clearDisplaySubscription(ctx);
        publishBattery(ctx.allocator, ctx.broker, .{});
        return;
    };

    const display_path = readDisplayDevicePath(ctx) catch |err| {
        log.info("UPower display device unavailable: {s}", .{@errorName(err)});
        clearDisplaySubscription(ctx);
        publishBattery(ctx.allocator, ctx.broker, .{ .onBattery = on_battery });
        return;
    };
    defer ctx.allocator.free(display_path);

    updateDisplaySubscription(ctx, display_path) catch |err|
        log.warn("failed to update UPower display subscription: {s}", .{@errorName(err)});

    const display_path_z = ctx.allocator.dupeZ(u8, display_path) catch |err| {
        log.warn("allocate UPower display path: {s}", .{@errorName(err)});
        publishBattery(ctx.allocator, ctx.broker, .{ .onBattery = on_battery });
        return;
    };
    defer ctx.allocator.free(display_path_z);

    const props = ctx.system.getAllProperties(
        UPOWER_DEST,
        display_path_z.ptr,
        UPOWER_DEVICE_IFACE,
    ) catch |err| {
        log.info("UPower display properties unavailable: {s}", .{@errorName(err)});
        publishBattery(ctx.allocator, ctx.broker, .{ .onBattery = on_battery });
        return;
    };
    defer ctx.system.freeReply(props);

    var parse_ctx = BatteryParseCtx{
        .snapshot = .{ .present = true, .onBattery = on_battery },
    };
    dbus.variant.dictIter(props, parseBatteryProperty, &parse_ctx) catch |err| {
        log.warn("parse UPower battery properties: {s}", .{@errorName(err)});
        publishBattery(ctx.allocator, ctx.broker, .{ .onBattery = on_battery });
        return;
    };
    parse_ctx.snapshot.timeTo = types.chooseTimeTo(
        parse_ctx.snapshot.state,
        parse_ctx.time_to_empty,
        parse_ctx.time_to_full,
    );

    publishBattery(ctx.allocator, ctx.broker, parse_ctx.snapshot);
}

fn readUPowerOnBattery(ctx: *ServiceCtx) !bool {
    const prop = try ctx.system.getProperty(UPOWER_DEST, UPOWER_PATH, UPOWER_IFACE, "OnBattery");
    defer ctx.system.freeReply(prop);
    return try dbus.variant.getBool(prop);
}

fn readDisplayDevicePath(ctx: *ServiceCtx) ![]u8 {
    const reply = try ctx.system.callSync(
        UPOWER_DEST,
        UPOWER_PATH,
        UPOWER_IFACE,
        "GetDisplayDevice",
        null,
        null,
        "(o)",
    );
    defer ctx.system.freeReply(reply);

    const path_text = try dbus.variant.tupleGet(ctx.allocator, reply, 0);
    defer ctx.allocator.free(path_text);
    return try dbus.variant.getString(ctx.allocator, path_text);
}

fn updateDisplaySubscription(ctx: *ServiceCtx, path: []const u8) !void {
    if (ctx.display_path) |current| {
        if (std.mem.eql(u8, current, path)) return;
        clearDisplaySubscription(ctx);
    }

    const owned_path = try ctx.allocator.dupeZ(u8, path);
    errdefer ctx.allocator.free(owned_path);

    ctx.display_sub = ctx.system.subscribePropertiesChanged(
        UPOWER_DEST,
        owned_path.ptr,
        onDisplayPropertiesChanged,
        ctx,
    );
    ctx.display_path = owned_path;
}

fn clearDisplaySubscription(ctx: *ServiceCtx) void {
    if (ctx.display_sub != 0) {
        ctx.system.signalUnsubscribe(ctx.display_sub);
        ctx.display_sub = 0;
    }
    if (ctx.display_path) |path| {
        ctx.allocator.free(path);
        ctx.display_path = null;
    }
}

const BatteryParseCtx = struct {
    snapshot: types.BatterySnapshot,
    time_to_empty: i64 = 0,
    time_to_full: i64 = 0,
};

fn parseBatteryProperty(key: [*c]const u8, value_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *BatteryParseCtx = @ptrCast(@alignCast(ptr.?));
    const name = std.mem.span(cString(key));
    const value = cString(value_text);

    if (std.mem.eql(u8, name, "State")) {
        ctx.snapshot.state = types.BatteryState.fromUPower(dbus.variant.getU32(value) catch return);
    } else if (std.mem.eql(u8, name, "Percentage")) {
        ctx.snapshot.percent = types.normalizedPercent(dbus.variant.getDouble(value) catch return);
    } else if (std.mem.eql(u8, name, "EnergyRate")) {
        ctx.snapshot.rateW = dbus.variant.getDouble(value) catch return;
    } else if (std.mem.eql(u8, name, "TimeToEmpty")) {
        ctx.time_to_empty = getI64ish(value) catch return;
    } else if (std.mem.eql(u8, name, "TimeToFull")) {
        ctx.time_to_full = getI64ish(value) catch return;
    } else if (std.mem.eql(u8, name, "IsPresent")) {
        ctx.snapshot.present = dbus.variant.getBool(value) catch return;
    } else if (std.mem.eql(u8, name, "Type")) {
        const device_type = dbus.variant.getU32(value) catch return;
        ctx.snapshot.present = ctx.snapshot.present and device_type != 0;
    }
}

fn getI64ish(value_text: [*:0]const u8) !i64 {
    return dbus.variant.getI64(value_text) catch {
        const unsigned = try dbus.variant.getU64(value_text);
        return @intCast(@min(unsigned, @as(u64, @intCast(std.math.maxInt(i64)))));
    };
}

fn refreshProfile(ctx: *ServiceCtx) void {
    const props = ctx.system.getAllProperties(PPD_DEST, PPD_PATH, PPD_IFACE) catch |err| {
        log.info("power-profiles-daemon unavailable: {s}", .{@errorName(err)});
        publishAbsentProfile(ctx.allocator, ctx.broker);
        return;
    };
    defer ctx.system.freeReply(props);

    publishProfileFromProperties(ctx.allocator, ctx.broker, props) catch |err| {
        log.warn("publish power profile: {s}", .{@errorName(err)});
        publishAbsentProfile(ctx.allocator, ctx.broker);
    };
}

const ProfileParseCtx = struct {
    allocator: std.mem.Allocator,
    active: ?[]u8 = null,
    profiles: std.json.Array,
};

fn publishProfileFromProperties(
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    props: [*:0]const u8,
) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var parse_ctx = ProfileParseCtx{
        .allocator = a,
        .profiles = .init(a),
    };
    try dbus.variant.dictIter(props, parseProfileProperty, &parse_ctx);

    var obj: std.json.ObjectMap = .empty;
    try obj.put(a, "active", if (parse_ctx.active) |active| .{ .string = active } else .null);
    try obj.put(a, "profiles", .{ .array = parse_ctx.profiles });

    broker.publish("power.profile", .{ .object = obj }) catch |err|
        log.warn("publish power.profile: {s}", .{@errorName(err)});
}

fn parseProfileProperty(key: [*c]const u8, value_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *ProfileParseCtx = @ptrCast(@alignCast(ptr.?));
    const name = std.mem.span(cString(key));
    const value = cString(value_text);

    if (std.mem.eql(u8, name, "ActiveProfile")) {
        ctx.active = dbus.variant.getString(ctx.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "Profiles")) {
        dbus.variant.arrayIter(value, parseProfileEntry, ctx) catch return;
    }
}

const ProfileEntryCtx = struct {
    allocator: std.mem.Allocator,
    profile: ?[]u8 = null,
    driver: ?[]u8 = null,
};

fn parseProfileEntry(elem_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const parent: *ProfileParseCtx = @ptrCast(@alignCast(ptr.?));
    var entry_ctx = ProfileEntryCtx{ .allocator = parent.allocator };
    dbus.variant.dictIter(cString(elem_text), parseProfileEntryProperty, &entry_ctx) catch return;

    var obj: std.json.ObjectMap = .empty;
    obj.put(parent.allocator, "profile", .{ .string = entry_ctx.profile orelse "" }) catch return;
    obj.put(parent.allocator, "driver", .{ .string = entry_ctx.driver orelse "" }) catch return;
    parent.profiles.append(.{ .object = obj }) catch return;
}

fn parseProfileEntryProperty(key: [*c]const u8, value_text: [*c]const u8, ptr: ?*anyopaque) callconv(.c) void {
    const ctx: *ProfileEntryCtx = @ptrCast(@alignCast(ptr.?));
    const name = std.mem.span(cString(key));
    const value = cString(value_text);

    if (std.mem.eql(u8, name, "Profile")) {
        ctx.profile = dbus.variant.getString(ctx.allocator, value) catch return;
    } else if (std.mem.eql(u8, name, "Driver")) {
        ctx.driver = dbus.variant.getString(ctx.allocator, value) catch return;
    }
}

fn publishBattery(
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    snapshot: types.BatterySnapshot,
) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "present", .{ .bool = snapshot.present }) catch return;
    obj.put(a, "state", .{ .string = snapshot.state.jsonName() }) catch return;
    obj.put(a, "percent", if (snapshot.percent) |v| .{ .float = v } else .null) catch return;
    obj.put(a, "timeTo", if (snapshot.timeTo) |v| .{ .integer = v } else .null) catch return;
    obj.put(a, "rateW", if (snapshot.rateW) |v| .{ .float = v } else .null) catch return;
    obj.put(a, "onBattery", .{ .bool = snapshot.onBattery }) catch return;

    broker.publish("power.battery", .{ .object = obj }) catch |err|
        log.warn("publish power.battery: {s}", .{@errorName(err)});
}

fn publishAbsentProfile(allocator: std.mem.Allocator, broker: *broker_mod.Broker) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    const profiles: std.json.Array = .init(a);
    obj.put(a, "active", .null) catch return;
    obj.put(a, "profiles", .{ .array = profiles }) catch return;

    broker.publish("power.profile", .{ .object = obj }) catch |err|
        log.warn("publish power.profile: {s}", .{@errorName(err)});
}

fn handleProfileSet(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    payload: std.json.Value,
) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const profile = payload.object.get("profile").?.string;

    const args = try propertySetStringArgs(allocator, PPD_IFACE, "ActiveProfile", profile);
    defer allocator.free(args);

    const reply = ctx.system.callSync(
        PPD_DEST,
        PPD_PATH,
        DBUS_PROPERTIES,
        "Set",
        args.ptr,
        "(ssv)",
        "()",
    ) catch |err| {
        return profileSetReply(allocator, false, profile, @errorName(err));
    };
    ctx.system.freeReply(reply);

    refreshProfile(ctx);
    return profileSetReply(allocator, true, profile, null);
}

fn propertySetStringArgs(
    allocator: std.mem.Allocator,
    interface_name: []const u8,
    property_name: []const u8,
    value: []const u8,
) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const writer = &out.writer;

    try writer.writeByte('(');
    try dbus.variant.writeStr(writer, interface_name);
    try writer.writeAll(", ");
    try dbus.variant.writeStr(writer, property_name);
    try writer.writeAll(", <");
    try dbus.variant.writeStr(writer, value);
    try writer.writeAll(">)");

    return try out.toOwnedSliceSentinel(0);
}

fn profileSetReply(
    allocator: std.mem.Allocator,
    ok: bool,
    profile: []const u8,
    message: ?[]const u8,
) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    errdefer obj.deinit(allocator);

    try obj.put(allocator, try allocator.dupe(u8, "ok"), .{ .bool = ok });
    try obj.put(allocator, try allocator.dupe(u8, "profile"), .{ .string = try allocator.dupe(u8, profile) });
    try obj.put(allocator, try allocator.dupe(u8, "error"), if (message) |msg| .{ .string = try allocator.dupe(u8, msg) } else .null);

    return .{ .object = obj };
}

fn cString(ptr: [*c]const u8) [*:0]const u8 {
    return @ptrCast(ptr);
}
