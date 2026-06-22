const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const dbus = @import("../dbus/dbus.zig");
const types = @import("types.zig");

const seam = @cImport(@cInclude("shell.h"));

const log = std.log.scoped(.notifications);

const BUS_NAME = "org.freedesktop.Notifications";
const OBJECT_PATH = "/org/freedesktop/Notifications";
const IFACE = "org.freedesktop.Notifications";
const MAX_NOTIFICATIONS = 64;

const introspection =
    \\<node>
    \\  <interface name="org.freedesktop.Notifications">
    \\    <method name="GetCapabilities">
    \\      <arg name="capabilities" type="as" direction="out"/>
    \\    </method>
    \\    <method name="Notify">
    \\      <arg name="app_name" type="s" direction="in"/>
    \\      <arg name="replaces_id" type="u" direction="in"/>
    \\      <arg name="app_icon" type="s" direction="in"/>
    \\      <arg name="summary" type="s" direction="in"/>
    \\      <arg name="body" type="s" direction="in"/>
    \\      <arg name="actions" type="as" direction="in"/>
    \\      <arg name="hints" type="a{sv}" direction="in"/>
    \\      <arg name="expire_timeout" type="i" direction="in"/>
    \\      <arg name="id" type="u" direction="out"/>
    \\    </method>
    \\    <method name="CloseNotification">
    \\      <arg name="id" type="u" direction="in"/>
    \\    </method>
    \\    <method name="GetServerInformation">
    \\      <arg name="name" type="s" direction="out"/>
    \\      <arg name="vendor" type="s" direction="out"/>
    \\      <arg name="version" type="s" direction="out"/>
    \\      <arg name="spec_version" type="s" direction="out"/>
    \\    </method>
    \\    <signal name="NotificationClosed">
    \\      <arg name="id" type="u"/>
    \\      <arg name="reason" type="u"/>
    \\    </signal>
    \\    <signal name="ActionInvoked">
    \\      <arg name="id" type="u"/>
    \\      <arg name="action_key" type="s"/>
    \\    </signal>
    \\  </interface>
    \\</node>
;

const Action = struct {
    key: []u8,
    label: []u8,
};

const Image = struct {
    kind: []u8,
    value: []u8,
    width: ?i64 = null,
    height: ?i64 = null,
    rowstride: ?i64 = null,
    has_alpha: ?bool = null,
};

const Notification = struct {
    active: bool,
    service: *ServiceCtx,
    id: u32,
    app_name: []u8,
    app_icon: []u8,
    summary: []u8,
    body: []u8,
    actions: []Action,
    image: ?Image,
    expire_timeout_ms: i32,
    timer_id: u32,
};

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    session: dbus.Conn,
    owned_name: dbus.OwnedName,
    registration_id: u32,
    slots: [MAX_NOTIFICATIONS]Notification,
    slot_count: u8,
    next_id: u32,
    name_acquired: bool,
};

pub const NotificationService = struct {
    ctx: *ServiceCtx,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !NotificationService {
        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .session = try dbus.Conn.connect(allocator, .session),
            .owned_name = .{ .owner_id = 0 },
            .registration_id = 0,
            .slots = undefined,
            .slot_count = 0,
            .next_id = 1,
            .name_acquired = false,
        };
        for (&ctx.slots) |*slot| slot.active = false;
        errdefer ctx.session.deinit();

        ctx.registration_id = try ctx.session.registerObject(
            OBJECT_PATH,
            introspection,
            onMethodCall,
            ctx,
        );
        errdefer ctx.session.unregisterObject(ctx.registration_id);

        ctx.owned_name = dbus.OwnedName.acquire(.session, BUS_NAME, onNameAcquired, onNameLost, ctx);
        try broker.registerCommand("notifications.invoke", .{ .context = ctx, .call = handleInvoke });
        try broker.registerCommand("notifications.close", .{ .context = ctx, .call = handleClose });

        return .{ .ctx = ctx };
    }

    pub fn stop(self: *NotificationService) void {
        const ctx = self.ctx;
        for (&ctx.slots) |*n| if (n.active) freeNotification(ctx, n);
        if (ctx.registration_id != 0) ctx.session.unregisterObject(ctx.registration_id);
        if (ctx.owned_name.owner_id != 0) ctx.owned_name.release();
        ctx.session.deinit();
        ctx.allocator.destroy(ctx);
    }
};

fn findNotification(ctx: *ServiceCtx, id: u32) ?*Notification {
    for (&ctx.slots) |*n| if (n.active and n.id == id) return n;
    return null;
}

fn allocNotification(ctx: *ServiceCtx) ?*Notification {
    if (ctx.slot_count >= MAX_NOTIFICATIONS) return null;
    for (&ctx.slots) |*slot| {
        if (!slot.active) {
            slot.active = true;
            ctx.slot_count += 1;
            return slot;
        }
    }
    return null;
}

fn freeNotification(ctx: *ServiceCtx, n: *Notification) void {
    if (n.timer_id != 0) seam.shell_timer_remove(n.timer_id);
    const a = ctx.allocator;
    a.free(n.app_name);
    a.free(n.app_icon);
    a.free(n.summary);
    a.free(n.body);
    for (n.actions) |action| {
        a.free(action.key);
        a.free(action.label);
    }
    a.free(n.actions);
    if (n.image) |img| {
        a.free(img.kind);
        a.free(img.value);
    }
}

fn removeNotification(ctx: *ServiceCtx, n: *Notification) void {
    freeNotification(ctx, n);
    n.active = false;
    ctx.slot_count -= 1;
}

fn onNameAcquired(name: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    ctx.name_acquired = true;
    log.info("owned D-Bus name {s}", .{std.mem.span(name)});
}

fn onNameLost(name: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    ctx.name_acquired = false;
    log.err("cannot own {s}; another notification server is already running", .{std.mem.span(name)});
}

fn onMethodCall(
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
    _ = sender;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(user.?));
    const method = std.mem.span(method_name);

    if (std.mem.eql(u8, method, "GetCapabilities")) {
        dbus.Conn.returnValue(invocation, "(['actions', 'body', 'icon-static'],)");
    } else if (std.mem.eql(u8, method, "GetServerInformation")) {
        dbus.Conn.returnValue(invocation, "('zig-shell', 'zig-shell', '0.1.0', '1.2')");
    } else if (std.mem.eql(u8, method, "Notify")) {
        const id = notify(ctx, cStr(params_text)) catch |err| {
            log.warn("Notify failed: {s}", .{@errorName(err)});
            dbus.Conn.returnError(invocation, "org.freedesktop.DBus.Error.Failed", "failed to parse notification");
            return;
        };
        var buf: [64]u8 = undefined;
        const reply = std.fmt.bufPrintZ(&buf, "(uint32 {d},)", .{id}) catch unreachable;
        dbus.Conn.returnValue(invocation, reply.ptr);
    } else if (std.mem.eql(u8, method, "CloseNotification")) {
        const id_raw = dbus.variant.tupleGet(ctx.allocator, cStr(params_text), 0) catch {
            dbus.Conn.returnError(invocation, "org.freedesktop.DBus.Error.InvalidArgs", "missing notification id");
            return;
        };
        defer ctx.allocator.free(id_raw);
        const id = dbus.variant.getU32(id_raw.ptr) catch {
            dbus.Conn.returnError(invocation, "org.freedesktop.DBus.Error.InvalidArgs", "bad notification id");
            return;
        };
        closeNotification(ctx, id, .closed);
        dbus.Conn.returnValue(invocation, "()");
    } else {
        dbus.Conn.returnError(invocation, "org.freedesktop.DBus.Error.UnknownMethod", "unknown notification method");
    }
}

fn notify(ctx: *ServiceCtx, params: [*:0]const u8) !u32 {
    const a = ctx.allocator;
    const app_name_raw = try dbus.variant.tupleGet(a, params, 0);
    defer a.free(app_name_raw);
    const replaces_raw = try dbus.variant.tupleGet(a, params, 1);
    defer a.free(replaces_raw);
    const app_icon_raw = try dbus.variant.tupleGet(a, params, 2);
    defer a.free(app_icon_raw);
    const summary_raw = try dbus.variant.tupleGet(a, params, 3);
    defer a.free(summary_raw);
    const body_raw = try dbus.variant.tupleGet(a, params, 4);
    defer a.free(body_raw);
    const actions_raw = try dbus.variant.tupleGet(a, params, 5);
    defer a.free(actions_raw);
    const hints_raw = try dbus.variant.tupleGet(a, params, 6);
    defer a.free(hints_raw);
    const timeout_raw = try dbus.variant.tupleGet(a, params, 7);
    defer a.free(timeout_raw);

    const replaces_id = try dbus.variant.getU32(replaces_raw.ptr);
    const id = if (replaces_id != 0 and findNotification(ctx, replaces_id) != null)
        replaces_id
    else blk: {
        const next = ctx.next_id;
        ctx.next_id +%= 1;
        if (ctx.next_id == 0) ctx.next_id = 1;
        break :blk next;
    };

    if (findNotification(ctx, id)) |existing| removeNotification(ctx, existing);

    const slot = allocNotification(ctx) orelse return error.OutOfMemory;
    errdefer {
        slot.active = false;
        ctx.slot_count -= 1;
    }

    const actions = try parseActions(a, actions_raw.ptr);
    errdefer freeActions(a, actions);
    const image = try parseImage(a, hints_raw.ptr, app_icon_raw.ptr);
    errdefer if (image) |img| freeImage(a, img);

    slot.* = .{
        .active = true,
        .service = ctx,
        .id = id,
        .app_name = try dbus.variant.getString(a, app_name_raw.ptr),
        .app_icon = try dbus.variant.getString(a, app_icon_raw.ptr),
        .summary = try dbus.variant.getString(a, summary_raw.ptr),
        .body = try dbus.variant.getString(a, body_raw.ptr),
        .actions = actions,
        .image = image,
        .expire_timeout_ms = try dbus.variant.getI32(timeout_raw.ptr),
        .timer_id = 0,
    };

    armTimer(ctx, slot);
    publishPosted(ctx, slot);
    return id;
}

fn armTimer(ctx: *ServiceCtx, n: *Notification) void {
    const timeout: i32 = if (n.expire_timeout_ms < 0) 5000 else n.expire_timeout_ms;
    if (timeout <= 0) return;
    n.timer_id = seam.shell_timer_add(@intCast(timeout), onExpire, n);
    if (n.timer_id == 0) log.warn("failed to create notification timeout", .{});
    _ = ctx;
}

fn onExpire(user: ?*anyopaque) callconv(.c) c_int {
    const n: *Notification = @ptrCast(@alignCast(user.?));
    n.timer_id = 0;
    if (n.active) closeNotification(n.service, n.id, .expired);
    return 0;
}

fn closeNotification(ctx: *ServiceCtx, id: u32, reason: types.CloseReason) void {
    const n = findNotification(ctx, id) orelse return;
    if (n.timer_id != 0) {
        seam.shell_timer_remove(n.timer_id);
        n.timer_id = 0;
    }
    emitClosed(ctx, id, reason);
    publishClosed(ctx, id, reason);
    removeNotification(ctx, n);
}

fn emitClosed(ctx: *ServiceCtx, id: u32, reason: types.CloseReason) void {
    var buf: [96]u8 = undefined;
    const args = std.fmt.bufPrintZ(&buf, "(uint32 {d}, uint32 {d})", .{ id, @intFromEnum(reason) }) catch return;
    ctx.session.emitSignal(null, OBJECT_PATH, IFACE, "NotificationClosed", args.ptr, "(uu)") catch |err|
        log.warn("emit NotificationClosed: {s}", .{@errorName(err)});
}

fn emitAction(ctx: *ServiceCtx, id: u32, action: []const u8) !void {
    var out: std.Io.Writer.Allocating = .init(ctx.allocator);
    defer out.deinit();
    const w = &out.writer;
    try w.print("(uint32 {d}, ", .{id});
    try dbus.variant.writeStr(w, action);
    try w.writeByte(')');
    const args = try out.toOwnedSliceSentinel(0);
    defer ctx.allocator.free(args);
    try ctx.session.emitSignal(null, OBJECT_PATH, IFACE, "ActionInvoked", args.ptr, "(us)");
}

fn handleInvoke(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const id: u32 = @intCast(payload.object.get("id").?.integer);
    const action = payload.object.get("action").?.string;
    if (findNotification(ctx, id) == null) return okReply(allocator, false, "unknown notification");
    emitAction(ctx, id, action) catch return okReply(allocator, false, "failed to emit ActionInvoked");
    return okReply(allocator, true, null);
}

fn handleClose(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const id: u32 = @intCast(payload.object.get("id").?.integer);
    if (findNotification(ctx, id) == null) return okReply(allocator, false, "unknown notification");
    closeNotification(ctx, id, .dismissed);
    return okReply(allocator, true, null);
}

fn parseActions(allocator: std.mem.Allocator, array_text: [*:0]const u8) ![]Action {
    var ctx: ActionParseCtx = .{ .allocator = allocator, .items = .empty, .pending_key = null };
    errdefer {
        freeActions(allocator, ctx.items.items);
        if (ctx.pending_key) |k| allocator.free(k);
        ctx.items.deinit(allocator);
    }
    try dbus.variant.arrayIter(array_text, collectAction, &ctx);
    if (ctx.pending_key) |k| allocator.free(k);
    return ctx.items.toOwnedSlice(allocator);
}

const ActionParseCtx = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(Action),
    pending_key: ?[]u8,
};

fn collectAction(elem_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ActionParseCtx = @ptrCast(@alignCast(user.?));
    const s = dbus.variant.getString(ctx.allocator, cStr(elem_text)) catch return;
    if (ctx.pending_key) |key| {
        ctx.items.append(ctx.allocator, .{ .key = key, .label = s }) catch {
            ctx.allocator.free(key);
            ctx.allocator.free(s);
        };
        ctx.pending_key = null;
    } else {
        ctx.pending_key = s;
    }
}

fn parseImage(allocator: std.mem.Allocator, hints_text: [*:0]const u8, app_icon_text: [*:0]const u8) !?Image {
    var ctx: ImageParseCtx = .{ .allocator = allocator, .image = null };
    try dbus.variant.dictIter(hints_text, parseImageHint, &ctx);
    if (ctx.image != null) return ctx.image;

    const app_icon = dbus.variant.getString(allocator, app_icon_text) catch return null;
    if (app_icon.len == 0) {
        allocator.free(app_icon);
        return null;
    }
    return .{ .kind = try allocator.dupe(u8, "named-icon"), .value = app_icon };
}

const ImageParseCtx = struct {
    allocator: std.mem.Allocator,
    image: ?Image,
};

fn parseImageHint(key_ptr: [*c]const u8, value_text: [*c]const u8, user: ?*anyopaque) callconv(.c) void {
    const ctx: *ImageParseCtx = @ptrCast(@alignCast(user.?));
    if (ctx.image != null) return;
    const key = std.mem.span(cStr(key_ptr));
    const value = cStr(value_text);
    if (std.mem.eql(u8, key, "image-data") or std.mem.eql(u8, key, "image_data") or std.mem.eql(u8, key, "icon_data")) {
        ctx.image = parseImageData(ctx.allocator, value) catch null;
    } else if (std.mem.eql(u8, key, "image-path")) {
        const path = dbus.variant.getString(ctx.allocator, value) catch return;
        ctx.image = .{ .kind = ctx.allocator.dupe(u8, "path") catch return, .value = path };
    }
}

fn parseImageData(allocator: std.mem.Allocator, tuple_text: [*:0]const u8) !Image {
    const width_raw = try dbus.variant.tupleGet(allocator, tuple_text, 0);
    defer allocator.free(width_raw);
    const height_raw = try dbus.variant.tupleGet(allocator, tuple_text, 1);
    defer allocator.free(height_raw);
    const rowstride_raw = try dbus.variant.tupleGet(allocator, tuple_text, 2);
    defer allocator.free(rowstride_raw);
    const alpha_raw = try dbus.variant.tupleGet(allocator, tuple_text, 3);
    defer allocator.free(alpha_raw);
    const data_raw = try dbus.variant.tupleGet(allocator, tuple_text, 6);
    defer allocator.free(data_raw);

    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(allocator);
    var bc: ByteCtx = .{ .allocator = allocator, .bytes = &bytes };
    try dbus.variant.arrayIter(data_raw.ptr, collectByte, &bc);

    const owned = try bytes.toOwnedSlice(allocator);
    defer allocator.free(owned);
    types.normalizeBigEndianArgb32InPlace(owned);
    const data_url = try types.base64DataUrl(allocator, "image/x-argb32", owned);
    return .{
        .kind = try allocator.dupe(u8, "argb32"),
        .value = data_url,
        .width = try dbus.variant.getI32(width_raw.ptr),
        .height = try dbus.variant.getI32(height_raw.ptr),
        .rowstride = try dbus.variant.getI32(rowstride_raw.ptr),
        .has_alpha = try dbus.variant.getBool(alpha_raw.ptr),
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

fn publishPosted(ctx: *ServiceCtx, n: *Notification) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var actions: std.json.Array = .init(a);
    for (n.actions) |action| {
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "key", .{ .string = action.key }) catch return;
        obj.put(a, "label", .{ .string = action.label }) catch return;
        actions.append(.{ .object = obj }) catch return;
    }

    var root: std.json.ObjectMap = .empty;
    root.put(a, "id", .{ .integer = n.id }) catch return;
    root.put(a, "appName", .{ .string = n.app_name }) catch return;
    root.put(a, "appIcon", .{ .string = n.app_icon }) catch return;
    root.put(a, "summary", .{ .string = n.summary }) catch return;
    root.put(a, "body", .{ .string = n.body }) catch return;
    root.put(a, "actions", .{ .array = actions }) catch return;
    root.put(a, "expireTimeoutMs", .{ .integer = n.expire_timeout_ms }) catch return;
    if (n.image) |img| {
        var image: std.json.ObjectMap = .empty;
        image.put(a, "kind", .{ .string = img.kind }) catch return;
        image.put(a, "value", .{ .string = img.value }) catch return;
        image.put(a, "width", if (img.width) |v| .{ .integer = v } else .null) catch return;
        image.put(a, "height", if (img.height) |v| .{ .integer = v } else .null) catch return;
        image.put(a, "rowstride", if (img.rowstride) |v| .{ .integer = v } else .null) catch return;
        image.put(a, "hasAlpha", if (img.has_alpha) |v| .{ .bool = v } else .null) catch return;
        root.put(a, "image", .{ .object = image }) catch return;
    } else {
        root.put(a, "image", .null) catch return;
    }

    ctx.broker.publish("notifications.posted", .{ .object = root }) catch |err|
        log.warn("publish notifications.posted: {s}", .{@errorName(err)});
}

fn publishClosed(ctx: *ServiceCtx, id: u32, reason: types.CloseReason) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var root: std.json.ObjectMap = .empty;
    root.put(a, "id", .{ .integer = id }) catch return;
    root.put(a, "reason", .{ .string = reason.jsonName() }) catch return;
    ctx.broker.publish("notifications.closed", .{ .object = root }) catch |err|
        log.warn("publish notifications.closed: {s}", .{@errorName(err)});
}

fn okReply(allocator: std.mem.Allocator, ok: bool, message: ?[]const u8) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, "ok", .{ .bool = ok });
    try obj.put(allocator, "error", if (message) |m| .{ .string = m } else .null);
    return .{ .object = obj };
}

fn freeActions(allocator: std.mem.Allocator, actions: []Action) void {
    for (actions) |action| {
        allocator.free(action.key);
        allocator.free(action.label);
    }
    allocator.free(actions);
}

fn freeImage(allocator: std.mem.Allocator, image: Image) void {
    allocator.free(image.kind);
    allocator.free(image.value);
}

fn cStr(ptr: [*c]const u8) [*:0]const u8 {
    return @ptrCast(ptr);
}
