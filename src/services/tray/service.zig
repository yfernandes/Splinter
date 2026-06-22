const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const dbus = @import("../dbus/dbus.zig");
const image_types = @import("../notifications/types.zig");

const log = std.log.scoped(.tray);

const WATCHER_BUS = "org.kde.StatusNotifierWatcher";
const WATCHER_PATH = "/StatusNotifierWatcher";
const WATCHER_IFACE = "org.kde.StatusNotifierWatcher";
const ITEM_IFACE = "org.kde.StatusNotifierItem";
const DBUSMENU_IFACE = "com.canonical.dbusmenu";
const PROPS_IFACE = "org.freedesktop.DBus.Properties";
const DBUS_DEST = "org.freedesktop.DBus";
const DBUS_PATH = "/org/freedesktop/DBus";
const DBUS_IFACE = "org.freedesktop.DBus";
const MAX_ITEMS = 64;

const introspection =
    \\<node>
    \\  <interface name="org.kde.StatusNotifierWatcher">
    \\    <method name="RegisterStatusNotifierItem">
    \\      <arg name="service" type="s" direction="in"/>
    \\    </method>
    \\    <method name="RegisterStatusNotifierHost">
    \\      <arg name="service" type="s" direction="in"/>
    \\    </method>
    \\    <signal name="StatusNotifierItemRegistered">
    \\      <arg name="service" type="s"/>
    \\    </signal>
    \\    <signal name="StatusNotifierItemUnregistered">
    \\      <arg name="service" type="s"/>
    \\    </signal>
    \\    <signal name="StatusNotifierHostRegistered"/>
    \\  </interface>
    \\</node>
;

const Icon = struct {
    kind: []u8,
    value: []u8,
    width: ?i64 = null,
    height: ?i64 = null,
};

const TrayItem = struct {
    active: bool,
    service: *ServiceCtx,
    id: []u8,
    bus_name: [:0]u8,
    object_path: [:0]u8,
    title: ?[]u8,
    status: ?[]u8,
    icon_name: ?[]u8,
    icon_pixmap: ?Icon,
    tooltip: ?[]u8,
    menu_path: ?[:0]u8,
    props_sub: dbus.SubId,
    item_signal_sub: dbus.SubId,
};

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    session: dbus.Conn,
    watcher_name: dbus.OwnedName,
    host_name: dbus.OwnedName,
    registration_id: u32,
    name_owner_sub: dbus.SubId,
    watcher_owned: bool,
    host_bus_name: [:0]u8,
    slots: [MAX_ITEMS]TrayItem,
    item_count: u8,
};

pub const TrayService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !TrayService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        const host = try allocPrintZ(allocator, "org.kde.StatusNotifierHost-{d}", .{std.os.linux.getpid()});
        errdefer allocator.free(host);

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .session = try dbus.Conn.connect(allocator, .session),
            .watcher_name = .{ .owner_id = 0 },
            .host_name = .{ .owner_id = 0 },
            .registration_id = 0,
            .name_owner_sub = 0,
            .watcher_owned = false,
            .host_bus_name = host,
            .slots = undefined,
            .item_count = 0,
        };
        for (&ctx.slots) |*slot| slot.active = false;
        errdefer ctx.session.deinit();

        ctx.registration_id = try ctx.session.registerObject(WATCHER_PATH, introspection, onWatcherMethod, ctx);
        errdefer ctx.session.unregisterObject(ctx.registration_id);

        ctx.watcher_name = dbus.OwnedName.acquire(.session, WATCHER_BUS, onWatcherAcquired, onWatcherLost, ctx);
        ctx.host_name = dbus.OwnedName.acquire(.session, ctx.host_bus_name.ptr, null, null, ctx);
        ctx.name_owner_sub = ctx.session.signalSubscribe(
            DBUS_DEST,
            DBUS_IFACE,
            "NameOwnerChanged",
            DBUS_PATH,
            onNameOwnerChanged,
            ctx,
        );

        try broker.registerCommand("tray.activate", .{ .context = ctx, .call = handleActivate });
        try broker.registerCommand("tray.menu.open", .{ .context = ctx, .call = handleMenuOpen });
        try broker.registerCommand("tray.menu.click", .{ .context = ctx, .call = handleMenuClick });

        registerHost(ctx);
        seedExistingWatcherItems(ctx);
        publishItems(ctx);

        return .{ .ctx = ctx };
    }

    pub fn stop(self: *TrayService) void {
        const ctx = self.ctx;
        for (&ctx.slots) |*item| if (item.active) freeItem(ctx, item);
        if (ctx.name_owner_sub != 0) ctx.session.signalUnsubscribe(ctx.name_owner_sub);
        if (ctx.registration_id != 0) ctx.session.unregisterObject(ctx.registration_id);
        if (ctx.watcher_name.owner_id != 0) ctx.watcher_name.release();
        if (ctx.host_name.owner_id != 0) ctx.host_name.release();
        ctx.allocator.free(ctx.host_bus_name);
        ctx.session.deinit();
        ctx.allocator.destroy(ctx);
    }
};

fn onWatcherAcquired(name: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    ctx.watcher_owned = true;
    log.info("owned D-Bus name {s}", .{std.mem.span(name)});
}

fn onWatcherLost(name: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    if (!ctx.watcher_owned) {
        log.info("{s} already owned; running as StatusNotifier host client", .{std.mem.span(name)});
    } else {
        log.warn("lost watcher name {s}; demoting to host client", .{std.mem.span(name)});
    }
    ctx.watcher_owned = false;
}

fn onWatcherMethod(
    object_path: [*c]const u8,
    interface_name: [*c]const u8,
    method_name: [*c]const u8,
    params_text: [*c]const u8,
    sender: [*c]const u8,
    invocation: ?*anyopaque,
    user: ?*anyopaque,
) callconv(.c) void {
    _ = object_path;
    _ = interface_name;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    const method = std.mem.span(method_name);

    if (std.mem.eql(u8, method, "RegisterStatusNotifierItem")) {
        const raw = dbus.variant.tupleGet(ctx.allocator, cStr(params_text), 0) catch {
            dbus.Conn.returnError(invocation, "org.freedesktop.DBus.Error.InvalidArgs", "missing item service");
            return;
        };
        defer ctx.allocator.free(raw);
        const service = dbus.variant.getString(ctx.allocator, raw.ptr) catch {
            dbus.Conn.returnError(invocation, "org.freedesktop.DBus.Error.InvalidArgs", "bad item service");
            return;
        };
        defer ctx.allocator.free(service);
        addRegisteredItem(ctx, std.mem.span(cStr(sender)), service) catch |err|
            log.warn("register tray item {s}: {s}", .{ service, @errorName(err) });
        emitWatcherSignal(ctx, "StatusNotifierItemRegistered", service);
        dbus.Conn.returnValue(invocation, "()");
    } else if (std.mem.eql(u8, method, "RegisterStatusNotifierHost")) {
        ctx.session.emitSignal(null, WATCHER_PATH, WATCHER_IFACE, "StatusNotifierHostRegistered", null, null) catch {};
        dbus.Conn.returnValue(invocation, "()");
    } else {
        dbus.Conn.returnError(invocation, "org.freedesktop.DBus.Error.UnknownMethod", "unknown watcher method");
    }
}

fn emitWatcherSignal(ctx: *ServiceCtx, signal: [*:0]const u8, service: []const u8) void {
    var out: std.Io.Writer.Allocating = .init(ctx.allocator);
    defer out.deinit();
    dbus.variant.writeStr(&out.writer, service) catch return;
    const token = out.toOwnedSliceSentinel(0) catch return;
    defer ctx.allocator.free(token);
    const args = allocPrintZ(ctx.allocator, "({s},)", .{token}) catch return;
    defer ctx.allocator.free(args);
    ctx.session.emitSignal(null, WATCHER_PATH, WATCHER_IFACE, signal, args.ptr, "(s)") catch {};
}

fn registerHost(ctx: *ServiceCtx) void {
    const args = dbus.variant.argStr(ctx.allocator, ctx.host_bus_name) catch return;
    defer ctx.allocator.free(args);
    const reply = ctx.session.callSync(WATCHER_BUS, WATCHER_PATH, WATCHER_IFACE, "RegisterStatusNotifierHost", args.ptr, "(s)", "()") catch return;
    ctx.session.freeReply(reply);
}

fn seedExistingWatcherItems(ctx: *ServiceCtx) void {
    const prop = ctx.session.getProperty(WATCHER_BUS, WATCHER_PATH, WATCHER_IFACE, "RegisteredStatusNotifierItems") catch return;
    defer ctx.session.freeReply(prop);
    dbus.variant.arrayIter(prop, seedItem, ctx) catch {};
}

fn seedItem(elem_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    const service = dbus.variant.getString(ctx.allocator, cStr(elem_text)) catch return;
    defer ctx.allocator.free(service);
    addRegisteredItem(ctx, service, service) catch |err|
        log.warn("seed tray item {s}: {s}", .{ service, @errorName(err) });
}

fn addRegisteredItem(ctx: *ServiceCtx, sender: []const u8, service: []const u8) !void {
    const resolved = resolveItemAddress(sender, service);
    if (findItem(ctx, resolved.bus, resolved.path) != null) return;

    const slot = allocItem(ctx) orelse return error.OutOfMemory;
    errdefer {
        slot.active = false;
        ctx.item_count -= 1;
    }

    const id = try std.fmt.allocPrint(ctx.allocator, "{s}|{s}", .{ resolved.bus, resolved.path });
    errdefer ctx.allocator.free(id);
    const bus = try ctx.allocator.dupeZ(u8, resolved.bus);
    errdefer ctx.allocator.free(bus);
    const path = try ctx.allocator.dupeZ(u8, resolved.path);
    errdefer ctx.allocator.free(path);

    slot.* = .{
        .active = true,
        .service = ctx,
        .id = id,
        .bus_name = bus,
        .object_path = path,
        .title = null,
        .status = null,
        .icon_name = null,
        .icon_pixmap = null,
        .tooltip = null,
        .menu_path = null,
        .props_sub = 0,
        .item_signal_sub = 0,
    };

    slot.props_sub = ctx.session.subscribePropertiesChanged(bus.ptr, path.ptr, onPropertiesChanged, slot);
    slot.item_signal_sub = ctx.session.signalSubscribe(bus.ptr, ITEM_IFACE, null, path.ptr, onItemSignal, slot);
    readItemProperties(slot) catch |err|
        log.warn("read tray item {s}: {s}", .{ id, @errorName(err) });
    publishItems(ctx);
}

const ResolvedItem = struct { bus: []const u8, path: []const u8 };

fn resolveItemAddress(sender: []const u8, service: []const u8) ResolvedItem {
    if (std.mem.startsWith(u8, service, "/")) return .{ .bus = sender, .path = service };
    const slash = std.mem.indexOfScalar(u8, service, '/');
    if (slash) |idx| return .{ .bus = service[0..idx], .path = service[idx..] };
    return .{ .bus = service, .path = "/StatusNotifierItem" };
}

fn allocItem(ctx: *ServiceCtx) ?*TrayItem {
    if (ctx.item_count >= MAX_ITEMS) return null;
    for (&ctx.slots) |*slot| {
        if (!slot.active) {
            slot.active = true;
            ctx.item_count += 1;
            return slot;
        }
    }
    return null;
}

fn findItem(ctx: *ServiceCtx, bus: []const u8, path: []const u8) ?*TrayItem {
    for (&ctx.slots) |*item| {
        if (item.active and std.mem.eql(u8, item.bus_name, bus) and std.mem.eql(u8, item.object_path, path)) return item;
    }
    return null;
}

fn findItemById(ctx: *ServiceCtx, id: []const u8) ?*TrayItem {
    for (&ctx.slots) |*item| if (item.active and std.mem.eql(u8, item.id, id)) return item;
    return null;
}

fn freeItem(ctx: *ServiceCtx, item: *TrayItem) void {
    if (item.props_sub != 0) ctx.session.signalUnsubscribe(item.props_sub);
    if (item.item_signal_sub != 0) ctx.session.signalUnsubscribe(item.item_signal_sub);
    const a = ctx.allocator;
    a.free(item.id);
    a.free(item.bus_name);
    a.free(item.object_path);
    if (item.title) |v| a.free(v);
    if (item.status) |v| a.free(v);
    if (item.icon_name) |v| a.free(v);
    if (item.icon_pixmap) |v| freeIcon(a, v);
    if (item.tooltip) |v| a.free(v);
    if (item.menu_path) |v| a.free(v);
}

fn removeItem(ctx: *ServiceCtx, item: *TrayItem) void {
    const service = ctx.allocator.dupe(u8, item.id) catch null;
    freeItem(ctx, item);
    item.active = false;
    ctx.item_count -= 1;
    publishItems(ctx);
    if (service) |s| {
        defer ctx.allocator.free(s);
        emitWatcherSignal(ctx, "StatusNotifierItemUnregistered", s);
    }
}

fn readItemProperties(item: *TrayItem) !void {
    const props = try item.service.session.getAllProperties(item.bus_name.ptr, item.object_path.ptr, ITEM_IFACE);
    defer item.service.session.freeReply(props);
    try dbus.variant.dictIter(props, parseItemProperty, item);
}

fn parseItemProperty(key_ptr: [*c]const u8, value_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const item: *TrayItem = @ptrCast(@alignCast(user.?));
    const a = item.service.allocator;
    const key = std.mem.span(cStr(key_ptr));
    const value = cStr(value_text);

    if (std.mem.eql(u8, key, "Id") or std.mem.eql(u8, key, "Title")) {
        replaceString(a, &item.title, dbus.variant.getString(a, value) catch return);
    } else if (std.mem.eql(u8, key, "Status")) {
        replaceString(a, &item.status, dbus.variant.getString(a, value) catch return);
    } else if (std.mem.eql(u8, key, "IconName")) {
        replaceString(a, &item.icon_name, dbus.variant.getString(a, value) catch return);
    } else if (std.mem.eql(u8, key, "IconPixmap")) {
        if (item.icon_pixmap) |old| freeIcon(a, old);
        item.icon_pixmap = parseIconPixmap(a, value) catch null;
    } else if (std.mem.eql(u8, key, "ToolTip")) {
        replaceString(a, &item.tooltip, parseTooltip(a, value) catch return);
    } else if (std.mem.eql(u8, key, "Menu")) {
        if (item.menu_path) |old| a.free(old);
        const path = dbus.variant.getString(a, value) catch {
            item.menu_path = null;
            return;
        };
        defer a.free(path);
        item.menu_path = a.dupeZ(u8, path) catch null;
    }
}

fn replaceString(allocator: std.mem.Allocator, slot: *?[]u8, value: []u8) void {
    if (slot.*) |old| allocator.free(old);
    slot.* = value;
}

fn parseTooltip(allocator: std.mem.Allocator, tuple_text: [*:0]const u8) ![]u8 {
    const title_raw = try dbus.variant.tupleGet(allocator, tuple_text, 2);
    defer allocator.free(title_raw);
    const desc_raw = try dbus.variant.tupleGet(allocator, tuple_text, 3);
    defer allocator.free(desc_raw);
    const title = dbus.variant.getString(allocator, title_raw.ptr) catch try allocator.dupe(u8, "");
    errdefer allocator.free(title);
    const desc = dbus.variant.getString(allocator, desc_raw.ptr) catch try allocator.dupe(u8, "");
    defer allocator.free(desc);
    if (title.len == 0) return allocator.dupe(u8, desc);
    if (desc.len == 0) return title;
    defer allocator.free(title);
    return std.fmt.allocPrint(allocator, "{s}\n{s}", .{ title, desc });
}

fn parseIconPixmap(allocator: std.mem.Allocator, array_text: [*:0]const u8) !?Icon {
    var ctx: PixmapCtx = .{ .allocator = allocator, .best = null, .best_area = 0 };
    try dbus.variant.arrayIter(array_text, parsePixmapEntry, &ctx);
    return ctx.best;
}

const PixmapCtx = struct {
    allocator: std.mem.Allocator,
    best: ?Icon,
    best_area: i64,
};

fn parsePixmapEntry(elem_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *PixmapCtx = @ptrCast(@alignCast(user.?));
    const icon = parseOnePixmap(ctx.allocator, cStr(elem_text)) catch return;
    const area = (icon.width orelse 0) * (icon.height orelse 0);
    if (area <= ctx.best_area) {
        freeIcon(ctx.allocator, icon);
        return;
    }
    if (ctx.best) |old| freeIcon(ctx.allocator, old);
    ctx.best = icon;
    ctx.best_area = area;
}

fn parseOnePixmap(allocator: std.mem.Allocator, tuple_text: [*:0]const u8) !Icon {
    const width_raw = try dbus.variant.tupleGet(allocator, tuple_text, 0);
    defer allocator.free(width_raw);
    const height_raw = try dbus.variant.tupleGet(allocator, tuple_text, 1);
    defer allocator.free(height_raw);
    const data_raw = try dbus.variant.tupleGet(allocator, tuple_text, 2);
    defer allocator.free(data_raw);
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(allocator);
    var bc: ByteCtx = .{ .allocator = allocator, .bytes = &bytes };
    try dbus.variant.arrayIter(data_raw.ptr, collectByte, &bc);
    const owned = try bytes.toOwnedSlice(allocator);
    defer allocator.free(owned);
    image_types.normalizeBigEndianArgb32InPlace(owned);
    const url = try image_types.base64DataUrl(allocator, "image/x-argb32", owned);
    return .{
        .kind = try allocator.dupe(u8, "argb32"),
        .value = url,
        .width = try dbus.variant.getI32(width_raw.ptr),
        .height = try dbus.variant.getI32(height_raw.ptr),
    };
}

const ByteCtx = struct {
    allocator: std.mem.Allocator,
    bytes: *std.ArrayList(u8),
};

fn collectByte(elem_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ByteCtx = @ptrCast(@alignCast(user.?));
    const b = dbus.variant.getU8(cStr(elem_text)) catch return;
    ctx.bytes.append(ctx.allocator, b) catch {};
}

fn freeIcon(allocator: std.mem.Allocator, icon: Icon) void {
    allocator.free(icon.kind);
    allocator.free(icon.value);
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
    const item: *TrayItem = @ptrCast(@alignCast(user.?));
    var changed = dbus.variant.parsePropertiesChanged(item.service.allocator, cStr(body_text)) catch return;
    defer changed.deinit(item.service.allocator);
    if (!std.mem.eql(u8, changed.interface_name, ITEM_IFACE)) return;
    dbus.variant.dictIter(changed.changed_text.ptr, parseItemProperty, item) catch {};
    publishItems(item.service);
}

fn onItemSignal(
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
    _ = body_text;
    const item: *TrayItem = @ptrCast(@alignCast(user.?));
    const signal = std.mem.span(cStr(signal_name));
    if (std.mem.eql(u8, signal, "NewIcon") or
        std.mem.eql(u8, signal, "NewToolTip") or
        std.mem.eql(u8, signal, "NewStatus"))
    {
        readItemProperties(item) catch {};
        publishItems(item.service);
    }
}

fn onNameOwnerChanged(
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
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    const a = ctx.allocator;
    const name_raw = dbus.variant.tupleGet(a, cStr(body_text), 0) catch return;
    defer a.free(name_raw);
    const name = dbus.variant.getString(a, name_raw.ptr) catch return;
    defer a.free(name);
    const new_raw = dbus.variant.tupleGet(a, cStr(body_text), 2) catch return;
    defer a.free(new_raw);
    const new_owner = dbus.variant.getString(a, new_raw.ptr) catch return;
    defer a.free(new_owner);
    if (new_owner.len != 0) return;
    for (&ctx.slots) |*item| {
        if (item.active and std.mem.eql(u8, item.bus_name, name)) {
            removeItem(ctx, item);
            return;
        }
    }
}

fn handleActivate(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const id = payload.object.get("id").?.string;
    const item = findItemById(ctx, id) orelse return okReply(allocator, false, "unknown tray item");
    const x = payload.object.get("x").?.integer;
    const y = payload.object.get("y").?.integer;
    const secondary = payload.object.get("secondary").?.bool;
    const args = try allocPrintZ(allocator, "(int32 {d}, int32 {d})", .{ x, y });
    defer allocator.free(args);
    const method: [*:0]const u8 = if (secondary) "SecondaryActivate" else "Activate";
    const reply = ctx.session.callSync(item.bus_name.ptr, item.object_path.ptr, ITEM_IFACE, method, args.ptr, "(ii)", "()") catch
        return okReply(allocator, false, "activation failed");
    ctx.session.freeReply(reply);
    return okReply(allocator, true, null);
}

fn handleMenuOpen(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const id = payload.object.get("id").?.string;
    const item = findItemById(ctx, id) orelse return okReply(allocator, false, "unknown tray item");
    publishMenu(ctx, item);
    return okReply(allocator, true, null);
}

fn handleMenuClick(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const id = payload.object.get("id").?.string;
    const item_id = payload.object.get("itemId").?.integer;
    const item = findItemById(ctx, id) orelse return okReply(allocator, false, "unknown tray item");
    const menu_path = item.menu_path orelse return okReply(allocator, false, "tray item has no menu");
    const args = try allocPrintZ(allocator, "(int32 {d}, 'clicked', <@ay []>, uint32 0)", .{item_id});
    defer allocator.free(args);
    const reply = ctx.session.callSync(item.bus_name.ptr, menu_path.ptr, DBUSMENU_IFACE, "Event", args.ptr, "(isvu)", "()") catch
        return okReply(allocator, false, "menu event failed");
    ctx.session.freeReply(reply);
    return okReply(allocator, true, null);
}

fn publishMenu(ctx: *ServiceCtx, item: *TrayItem) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var items: std.json.Array = .init(a);
    if (item.menu_path) |menu_path| {
        const reply = ctx.session.callSync(
            item.bus_name.ptr,
            menu_path.ptr,
            DBUSMENU_IFACE,
            "GetLayout",
            "(int32 0, int32 -1, [])",
            "(iias)",
            "(u(ia{sv}av))",
        ) catch null;
        if (reply) |r| {
            defer ctx.session.freeReply(r);
            const layout_raw = dbus.variant.tupleGet(a, r, 1) catch null;
            if (layout_raw) |layout| {
                parseMenuChildren(a, layout.ptr, null, &items) catch {};
            }
        }
    }

    var root: std.json.ObjectMap = .empty;
    root.put(a, "id", .{ .string = item.id }) catch return;
    root.put(a, "items", .{ .array = items }) catch return;
    ctx.broker.publish("tray.menu", .{ .object = root }) catch |err|
        log.warn("publish tray.menu: {s}", .{@errorName(err)});
}

fn parseMenuChildren(allocator: std.mem.Allocator, layout_text: [*:0]const u8, parent_id: ?i64, out: *std.json.Array) !void {
    const children_raw = try dbus.variant.tupleGet(allocator, layout_text, 2);
    defer allocator.free(children_raw);
    var ctx: MenuParseCtx = .{ .allocator = allocator, .parent_id = parent_id, .out = out };
    try dbus.variant.arrayIter(children_raw.ptr, parseMenuChild, &ctx);
}

const MenuParseCtx = struct {
    allocator: std.mem.Allocator,
    parent_id: ?i64,
    out: *std.json.Array,
};

fn parseMenuChild(elem_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *MenuParseCtx = @ptrCast(@alignCast(user.?));
    appendMenuNode(ctx.allocator, cStr(elem_text), ctx.parent_id, ctx.out) catch return;
}

fn appendMenuNode(allocator: std.mem.Allocator, node_text: [*:0]const u8, parent_id: ?i64, out: *std.json.Array) !void {
    const id_raw = try dbus.variant.tupleGet(allocator, node_text, 0);
    defer allocator.free(id_raw);
    const props_raw = try dbus.variant.tupleGet(allocator, node_text, 1);
    defer allocator.free(props_raw);
    const id = try dbus.variant.getI32(id_raw.ptr);

    var props: MenuProps = .{ .allocator = allocator };
    dbus.variant.dictIter(props_raw.ptr, parseMenuProperty, &props) catch {};

    var obj: std.json.ObjectMap = .empty;
    obj.put(allocator, "id", .{ .integer = id }) catch return error.OutOfMemory;
    obj.put(allocator, "parentId", if (parent_id) |v| .{ .integer = v } else .null) catch return error.OutOfMemory;
    obj.put(allocator, "label", .{ .string = props.label orelse "" }) catch return error.OutOfMemory;
    obj.put(allocator, "enabled", .{ .bool = props.enabled }) catch return error.OutOfMemory;
    obj.put(allocator, "visible", .{ .bool = props.visible }) catch return error.OutOfMemory;
    try out.append(.{ .object = obj });
    parseMenuChildren(allocator, node_text, id, out) catch {};
}

const MenuProps = struct {
    allocator: std.mem.Allocator,
    label: ?[]u8 = null,
    enabled: bool = true,
    visible: bool = true,
};

fn parseMenuProperty(key_ptr: [*c]const u8, value_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const props: *MenuProps = @ptrCast(@alignCast(user.?));
    const key = std.mem.span(cStr(key_ptr));
    const value = cStr(value_text);
    if (std.mem.eql(u8, key, "label")) {
        props.label = dbus.variant.getString(props.allocator, value) catch null;
    } else if (std.mem.eql(u8, key, "enabled")) {
        props.enabled = dbus.variant.getBool(value) catch true;
    } else if (std.mem.eql(u8, key, "visible")) {
        props.visible = dbus.variant.getBool(value) catch true;
    }
}

fn publishItems(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var arr: std.json.Array = .init(a);
    for (&ctx.slots) |*item| {
        if (!item.active) continue;
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "id", .{ .string = item.id }) catch return;
        obj.put(a, "busName", .{ .string = item.bus_name }) catch return;
        obj.put(a, "objectPath", .{ .string = item.object_path }) catch return;
        obj.put(a, "title", if (item.title) |v| .{ .string = v } else .null) catch return;
        obj.put(a, "status", if (item.status) |v| .{ .string = v } else .null) catch return;
        obj.put(a, "tooltip", if (item.tooltip) |v| .{ .string = v } else .null) catch return;
        if (item.icon_name) |name| {
            var icon: std.json.ObjectMap = .empty;
            icon.put(a, "kind", .{ .string = "named-icon" }) catch return;
            icon.put(a, "value", .{ .string = name }) catch return;
            icon.put(a, "width", .null) catch return;
            icon.put(a, "height", .null) catch return;
            obj.put(a, "icon", .{ .object = icon }) catch return;
        } else if (item.icon_pixmap) |pix| {
            var icon: std.json.ObjectMap = .empty;
            icon.put(a, "kind", .{ .string = pix.kind }) catch return;
            icon.put(a, "value", .{ .string = pix.value }) catch return;
            icon.put(a, "width", if (pix.width) |v| .{ .integer = v } else .null) catch return;
            icon.put(a, "height", if (pix.height) |v| .{ .integer = v } else .null) catch return;
            obj.put(a, "icon", .{ .object = icon }) catch return;
        } else {
            obj.put(a, "icon", .null) catch return;
        }
        arr.append(.{ .object = obj }) catch return;
    }
    var root: std.json.ObjectMap = .empty;
    root.put(a, "items", .{ .array = arr }) catch return;
    ctx.broker.publish("tray.items", .{ .object = root }) catch |err|
        log.warn("publish tray.items: {s}", .{@errorName(err)});
}

fn okReply(allocator: std.mem.Allocator, ok: bool, message: ?[]const u8) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = ok });
    try obj.put(allocator, "error", if (message) |m| .{ .string = m } else .null);
    return .{ .object = obj };
}

fn cStr(ptr: [*c]const u8) [*:0]const u8 {
    return @ptrCast(ptr);
}

fn allocPrintZ(allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try out.writer.print(fmt, args);
    return out.toOwnedSliceSentinel(0);
}
