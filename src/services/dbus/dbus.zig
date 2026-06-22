// GIO D-Bus client helper — Zig public surface.
//
// Usage pattern:
//
//   var sys = try dbus.Conn.connect(allocator, .system);
//   defer sys.deinit();
//
//   // Synchronous call (result lives until freeReply is called)
//   const reply = try sys.callSync("org.freedesktop.UPower", "/org/freedesktop/UPower",
//       "org.freedesktop.DBus.Properties", "GetAll", "('org.freedesktop.UPower')", "(s)", "(a{sv})");
//   defer sys.freeReply(reply);
//
//   // Extract a property from the a{sv} body
//   const dict_text = try variant.tupleGet(allocator, reply, 0);
//   defer allocator.free(dict_text);
//   variant.dictIter(dict_text, myCallback, ctx);
//
//   // Property watch shorthand
//   const sub = try sys.subscribePropertiesChanged(
//       "org.freedesktop.UPower", "/org/freedesktop/UPower/devices/battery_BAT0",
//       onPropsChanged, ctx);
//   defer sys.signalUnsubscribe(sub);
//
// All callbacks fire on the GLib main loop thread; broker.publish() needs
// no extra marshalling (threading contract from M01-T02).

const std = @import("std");
pub const variant = @import("variant.zig");

const c = @cImport(@cInclude("dbus.h"));

pub const BusType = enum(c_int) {
    system  = 0,
    session = 1,
};

pub const SubId = c.ShellDBusSubId;
pub const SignalFn = c.ShellDBusSignalFn;
pub const ReplyFn  = c.ShellDBusReplyFn;
pub const MethodFn = c.ShellDBusMethodFn;
pub const ObjectFn = c.ShellDBusObjectFn;
pub const DictFn   = c.ShellDBusDictFn;
pub const ArrayFn  = c.ShellDBusArrayFn;
pub const NameAcquiredFn = c.ShellDBusNameAcquiredFn;
pub const NameLostFn     = c.ShellDBusNameLostFn;

pub const Error = error{
    ConnectFailed,
    CallFailed,
    ParseFailed,
    OutOfMemory,
    RegisterFailed,
};

pub const Conn = struct {
    handle: *c.ShellDBusConn,
    allocator: std.mem.Allocator,

    // -----------------------------------------------------------------------
    // Lifecycle
    // -----------------------------------------------------------------------

    pub fn connect(allocator: std.mem.Allocator, bus_type: BusType) Error!Conn {
        const h = c.shell_dbus_connect(@intFromEnum(bus_type)) orelse return error.ConnectFailed;
        return .{ .handle = h, .allocator = allocator };
    }

    pub fn deinit(self: *Conn) void {
        c.shell_dbus_unref(self.handle);
    }

    // -----------------------------------------------------------------------
    // Method calls
    // -----------------------------------------------------------------------

    /// Synchronous call.  Returns the raw reply tuple text as a borrowed C string.
    /// Caller must call conn.freeReply(result) when done.
    pub fn callSync(
        self: *Conn,
        destination: [*:0]const u8,
        object_path: [*:0]const u8,
        interface_name: [*:0]const u8,
        method_name: [*:0]const u8,
        args_text: ?[*:0]const u8,
        args_type: ?[*:0]const u8,
        reply_type: ?[*:0]const u8,
    ) Error![*:0]u8 {
        const r = c.shell_dbus_call_sync(
            self.handle, destination, object_path, interface_name, method_name,
            if (args_text) |a| a else null,
            if (args_type) |t| t else null,
            if (reply_type) |r2| r2 else null,
        ) orelse return error.CallFailed;
        return r;
    }

    pub fn freeReply(_: *Conn, text: [*:0]u8) void {
        c.shell_dbus_free_string(text);
    }

    /// Async call; callback fires on the GLib main loop.
    pub fn call(
        self: *Conn,
        destination: [*:0]const u8,
        object_path: [*:0]const u8,
        interface_name: [*:0]const u8,
        method_name: [*:0]const u8,
        args_text: ?[*:0]const u8,
        args_type: ?[*:0]const u8,
        callback: ReplyFn,
        user: ?*anyopaque,
    ) void {
        c.shell_dbus_call(
            self.handle, destination, object_path, interface_name, method_name,
            if (args_text) |a| a else null,
            if (args_type) |t| t else null,
            callback, user,
        );
    }

    // -----------------------------------------------------------------------
    // Property helpers
    // -----------------------------------------------------------------------

    /// Get a single property.  Returns borrowed C string; free with freeReply().
    pub fn getProperty(
        self: *Conn,
        destination: [*:0]const u8,
        object_path: [*:0]const u8,
        interface_name: [*:0]const u8,
        property_name: [*:0]const u8,
    ) Error![*:0]u8 {
        return c.shell_dbus_get_property(
            self.handle, destination, object_path, interface_name, property_name,
        ) orelse error.CallFailed;
    }

    /// GetAll properties.  Returns a{sv} text; free with freeReply().
    pub fn getAllProperties(
        self: *Conn,
        destination: [*:0]const u8,
        object_path: [*:0]const u8,
        interface_name: [*:0]const u8,
    ) Error![*:0]u8 {
        return c.shell_dbus_get_all_properties(
            self.handle, destination, object_path, interface_name,
        ) orelse error.CallFailed;
    }

    // -----------------------------------------------------------------------
    // Signal subscription
    // -----------------------------------------------------------------------

    pub fn signalSubscribe(
        self: *Conn,
        sender: ?[*:0]const u8,
        interface_name: ?[*:0]const u8,
        signal_name: ?[*:0]const u8,
        object_path: ?[*:0]const u8,
        callback: SignalFn,
        user: ?*anyopaque,
    ) SubId {
        return c.shell_dbus_signal_subscribe(
            self.handle,
            if (sender) |s| s else null,
            if (interface_name) |i| i else null,
            if (signal_name) |n| n else null,
            if (object_path) |p| p else null,
            callback, user,
        );
    }

    pub fn signalUnsubscribe(self: *Conn, id: SubId) void {
        c.shell_dbus_signal_unsubscribe(self.handle, id);
    }

    /// Convenience: subscribe to org.freedesktop.DBus.Properties.PropertiesChanged.
    pub fn subscribePropertiesChanged(
        self: *Conn,
        sender: ?[*:0]const u8,
        object_path: ?[*:0]const u8,
        callback: SignalFn,
        user: ?*anyopaque,
    ) SubId {
        return self.signalSubscribe(
            sender,
            "org.freedesktop.DBus.Properties",
            "PropertiesChanged",
            object_path,
            callback, user,
        );
    }

    // -----------------------------------------------------------------------
    // ObjectManager
    // -----------------------------------------------------------------------

    pub fn objectManagerWalk(
        self: *Conn,
        destination: [*:0]const u8,
        object_manager_path: [*:0]const u8,
        callback: ObjectFn,
        user: ?*anyopaque,
    ) Error!void {
        if (c.shell_dbus_object_manager_walk(
            self.handle, destination, object_manager_path, callback, user,
        ) != 0) return error.CallFailed;
    }

    pub fn objectManagerWatchAdded(
        self: *Conn,
        sender: ?[*:0]const u8,
        callback: SignalFn,
        user: ?*anyopaque,
    ) SubId {
        return c.shell_dbus_object_manager_watch_added(
            self.handle,
            if (sender) |s| s else null,
            callback, user,
        );
    }

    pub fn objectManagerWatchRemoved(
        self: *Conn,
        sender: ?[*:0]const u8,
        callback: SignalFn,
        user: ?*anyopaque,
    ) SubId {
        return c.shell_dbus_object_manager_watch_removed(
            self.handle,
            if (sender) |s| s else null,
            callback, user,
        );
    }

    // -----------------------------------------------------------------------
    // Export an object
    // -----------------------------------------------------------------------

    pub fn registerObject(
        self: *Conn,
        object_path: [*:0]const u8,
        introspection_xml: [*:0]const u8,
        method_call_fn: MethodFn,
        user: ?*anyopaque,
    ) Error!u32 {
        const id = c.shell_dbus_register_object(
            self.handle, object_path, introspection_xml, method_call_fn, user,
        );
        if (id == 0) return error.RegisterFailed;
        return id;
    }

    pub fn returnValue(invocation: ?*anyopaque, reply_text: ?[*:0]const u8) void {
        c.shell_dbus_return_value(invocation, if (reply_text) |r| r else null);
    }

    pub fn returnError(
        invocation: ?*anyopaque,
        error_name: [*:0]const u8,
        error_message: [*:0]const u8,
    ) void {
        c.shell_dbus_return_error(invocation, error_name, error_message);
    }

    pub fn unregisterObject(self: *Conn, registration_id: u32) void {
        c.shell_dbus_unregister_object(self.handle, registration_id);
    }

    pub fn emitSignal(
        self: *Conn,
        destination_bus_name: ?[*:0]const u8,
        object_path: [*:0]const u8,
        interface_name: [*:0]const u8,
        signal_name: [*:0]const u8,
        params_text: ?[*:0]const u8,
        params_type: ?[*:0]const u8,
    ) Error!void {
        if (c.shell_dbus_emit_signal(
            self.handle,
            if (destination_bus_name) |d| d else null,
            object_path,
            interface_name,
            signal_name,
            if (params_text) |p| p else null,
            if (params_type) |t| t else null,
        ) != 0) return error.CallFailed;
    }
};

// ---------------------------------------------------------------------------
// Own a D-Bus service name  (not tied to a Conn)
// ---------------------------------------------------------------------------

pub const OwnedName = struct {
    owner_id: u32,

    pub fn acquire(
        bus_type: BusType,
        name: [*:0]const u8,
        on_acquired: NameAcquiredFn,
        on_lost: NameLostFn,
        user: ?*anyopaque,
    ) OwnedName {
        return acquireWithOptions(bus_type, name, false, on_acquired, on_lost, user);
    }

    pub fn acquireReplacing(
        bus_type: BusType,
        name: [*:0]const u8,
        on_acquired: NameAcquiredFn,
        on_lost: NameLostFn,
        user: ?*anyopaque,
    ) OwnedName {
        return acquireWithOptions(bus_type, name, true, on_acquired, on_lost, user);
    }

    pub fn acquireWithOptions(
        bus_type: BusType,
        name: [*:0]const u8,
        replace_existing: bool,
        on_acquired: NameAcquiredFn,
        on_lost: NameLostFn,
        user: ?*anyopaque,
    ) OwnedName {
        const id = c.shell_dbus_own_name(
            @intFromEnum(bus_type), name, if (replace_existing) 1 else 0, on_acquired, on_lost, user,
        );
        return .{ .owner_id = id };
    }

    pub fn release(self: *OwnedName) void {
        c.shell_dbus_unown_name(self.owner_id);
        self.owner_id = 0;
    }
};
