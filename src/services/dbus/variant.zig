// GVariant text format bridge.
//
// The C shim serialises all D-Bus values to/from GVariant text format via
// g_variant_print(v, TRUE) (type-annotated output).  This module provides:
//
//   - Typed extractors backed by C helpers — no Zig-side GVariant text parser.
//   - Builder helpers for constructing args strings to pass to the C layer.
//   - A dict iterator that calls a Zig closure for each key/value pair.
//
// GVariant text format reference (annotated output):
//   s / o   → 'string value'  /  objectpath '/org/foo'
//   u       → uint32 42
//   i       → int32 -5
//   x       → int64 1234
//   t       → uint64 1234
//   y       → byte 0x41
//   b       → true / false
//   d       → 1.5
//   v       → <uint32 42>   (variant box, automatically unboxed by dict_iter)
//   as      → ['a', 'b']
//   ay      → [byte 0x01, byte 0x02]
//   a{sv}   → {'key': <uint32 42>, 'other': <'val'>}
//   (T...)  → (1, 2, 3)

const std = @import("std");
const c = @cImport(@cInclude("dbus.h"));

pub const Error = error{
    TypeMismatch,
    ParseFailed,
    OutOfMemory,
};

// ---------------------------------------------------------------------------
// Extractors  (Zig wrappers over C helpers)
// ---------------------------------------------------------------------------

pub fn getBool(text: [*:0]const u8) Error!bool {
    var v: c_int = 0;
    if (c.shell_dbus_text_get_bool(text, &v) != 0) return error.TypeMismatch;
    return v != 0;
}

pub fn getU8(text: [*:0]const u8) Error!u8 {
    var v: u8 = 0;
    if (c.shell_dbus_text_get_u8(text, &v) != 0) return error.TypeMismatch;
    return v;
}

pub fn getI32(text: [*:0]const u8) Error!i32 {
    var v: i32 = 0;
    if (c.shell_dbus_text_get_i32(text, &v) != 0) return error.TypeMismatch;
    return v;
}

pub fn getU32(text: [*:0]const u8) Error!u32 {
    var v: u32 = 0;
    if (c.shell_dbus_text_get_u32(text, &v) != 0) return error.TypeMismatch;
    return v;
}

pub fn getI64(text: [*:0]const u8) Error!i64 {
    var v: i64 = 0;
    if (c.shell_dbus_text_get_i64(text, &v) != 0) return error.TypeMismatch;
    return v;
}

pub fn getU64(text: [*:0]const u8) Error!u64 {
    var v: u64 = 0;
    if (c.shell_dbus_text_get_u64(text, &v) != 0) return error.TypeMismatch;
    return v;
}

pub fn getDouble(text: [*:0]const u8) Error!f64 {
    var v: f64 = 0;
    if (c.shell_dbus_text_get_double(text, &v) != 0) return error.TypeMismatch;
    return v;
}

/// Caller owns the returned slice; free with allocator.free().
pub fn getString(allocator: std.mem.Allocator, text: [*:0]const u8) Error![]u8 {
    const raw = c.shell_dbus_text_get_string(text) orelse return error.TypeMismatch;
    defer c.shell_dbus_free_string(raw);
    return allocator.dupe(u8, std.mem.span(raw)) catch error.OutOfMemory;
}

/// Get tuple element [index] as an owned sentinel slice.  Free with allocator.free().
pub fn tupleGet(allocator: std.mem.Allocator, tuple_text: [*:0]const u8, index: c_int) Error![:0]u8 {
    const raw = c.shell_dbus_text_tuple_get(tuple_text, index) orelse return error.ParseFailed;
    defer c.shell_dbus_free_string(raw);
    const s = std.mem.span(raw);
    const copy = allocator.allocSentinel(u8, s.len, 0) catch return error.OutOfMemory;
    @memcpy(copy[0..s.len], s);
    return copy;
}

// ---------------------------------------------------------------------------
// Dict iteration  (a{sv})
// ---------------------------------------------------------------------------

/// Callback type for dictForEach: called once per key/value pair.
/// key: borrowed C string (valid only during callback).
/// value_text: borrowed type-annotated GVariant text (valid only during callback).
pub const DictCallback = *const fn (key: [*c]const u8, value_text: [*c]const u8, ctx: ?*anyopaque) callconv(.c) void;

/// Iterate an a{sv} text representation, calling cb for each key/unboxed-value pair.
pub fn dictIter(dict_text: [*:0]const u8, cb: DictCallback, ctx: ?*anyopaque) Error!void {
    if (c.shell_dbus_text_dict_iter(dict_text, cb, ctx) != 0) return error.ParseFailed;
}

/// Iterate an array text (as, ay, …), calling cb for each element.
pub const ArrayCallback = *const fn (elem_text: [*c]const u8, ctx: ?*anyopaque) callconv(.c) void;

pub fn arrayIter(array_text: [*:0]const u8, cb: ArrayCallback, ctx: ?*anyopaque) Error!void {
    if (c.shell_dbus_text_array_iter(array_text, cb, ctx) != 0) return error.ParseFailed;
}

// ---------------------------------------------------------------------------
// Builder helpers  (GVariant text format arg construction)
// ---------------------------------------------------------------------------

/// Escape s for use as a single-quoted string in GVariant text format.
/// Returns an owned slice; caller frees with allocator.free().
fn escapeString(allocator: std.mem.Allocator, s: []const u8) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(allocator);
    try buf.append(allocator, '\'');
    for (s) |ch| {
        switch (ch) {
            '\\' => try buf.appendSlice(allocator, "\\\\"),
            '\'' => try buf.appendSlice(allocator, "\\'"),
            '\n' => try buf.appendSlice(allocator, "\\n"),
            '\r' => try buf.appendSlice(allocator, "\\r"),
            '\t' => try buf.appendSlice(allocator, "\\t"),
            else => try buf.append(allocator, ch),
        }
    }
    try buf.append(allocator, '\'');
    return buf.toOwnedSlice(allocator);
}

/// Build a one-string args tuple: "('value',)".
/// Returns owned sentinel slice; caller frees with allocator.free().
pub fn argStr(allocator: std.mem.Allocator, s: []const u8) ![:0]u8 {
    const escaped = try escapeString(allocator, s);
    defer allocator.free(escaped);
    return allocPrintZ(allocator, "({s},)", .{escaped});
}

/// Build a two-string args tuple: "('a', 'b')".
pub fn argStr2(allocator: std.mem.Allocator, a: []const u8, b: []const u8) ![:0]u8 {
    const ea = try escapeString(allocator, a);
    defer allocator.free(ea);
    const eb = try escapeString(allocator, b);
    defer allocator.free(eb);
    return allocPrintZ(allocator, "({s}, {s})", .{ ea, eb });
}

/// Build a one-uint32 args tuple: "(uint32 N)".
pub fn argU32(allocator: std.mem.Allocator, n: u32) ![:0]u8 {
    return allocPrintZ(allocator, "(uint32 {d})", .{n});
}

/// Build a boolean arg tuple: "(true)" or "(false)".
pub fn argBool(allocator: std.mem.Allocator, v: bool) ![:0]u8 {
    return allocPrintZ(allocator, "({s})", .{if (v) "true" else "false"});
}

/// Build a one-int64 args tuple: "(int64 N)".
pub fn argI64(allocator: std.mem.Allocator, n: i64) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try out.writer.print("(int64 {d})", .{n});
    return out.toOwnedSliceSentinel(0);
}

/// Build an empty args tuple "()".
pub fn argNone(allocator: std.mem.Allocator) ![:0]u8 {
    return allocPrintZ(allocator, "()", .{});
}

fn allocPrintZ(allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) ![:0]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try out.writer.print(fmt, args);
    return out.toOwnedSliceSentinel(0);
}

/// Write a uint32 value token (no surrounding tuple).
pub fn writeU32(writer: anytype, n: u32) !void {
    try writer.print("uint32 {d}", .{n});
}

/// Write a bool value token.
pub fn writeBool(writer: anytype, v: bool) !void {
    try writer.writeAll(if (v) "true" else "false");
}

/// Write an escaped single-quoted string token.
pub fn writeStr(writer: anytype, s: []const u8) !void {
    try writer.writeByte('\'');
    for (s) |ch| {
        switch (ch) {
            '\\' => try writer.writeAll("\\\\"),
            '\'' => try writer.writeAll("\\'"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => try writer.writeByte(ch),
        }
    }
    try writer.writeByte('\'');
}

/// Write an object path token.
pub fn writeObjectPath(writer: anytype, path: []const u8) !void {
    try writer.writeAll("objectpath '");
    try writer.writeAll(path);
    try writer.writeByte('\'');
}

/// Write a byte array token from a slice.
pub fn writeByteArray(writer: anytype, data: []const u8) !void {
    try writer.writeByte('[');
    for (data, 0..) |b, i| {
        if (i > 0) try writer.writeAll(", ");
        try writer.print("byte 0x{x:0>2}", .{b});
    }
    try writer.writeByte(']');
}

// ---------------------------------------------------------------------------
// Convenience: parse a PropertiesChanged signal body (sa{sv}as)
//
// The body_text from shell_dbus_signal_subscribe for PropertiesChanged is
// the full parameters tuple.  Extract the three elements:
//   [0] s   — interface name
//   [1] a{sv} — changed properties
//   [2] as  — invalidated property names
// ---------------------------------------------------------------------------

pub const PropertiesChanged = struct {
    /// Interface for which properties changed.  Owned by caller; allocator.free().
    interface_name: []u8,
    /// a{sv} text; use variant.dictIter to walk.  Owned; allocator.free().
    changed_text: [:0]u8,
    /// as text; use variant.arrayIter to walk.  Owned; allocator.free().
    invalidated_text: [:0]u8,

    pub fn deinit(self: *PropertiesChanged, allocator: std.mem.Allocator) void {
        allocator.free(self.interface_name);
        allocator.free(self.changed_text);
        allocator.free(self.invalidated_text);
    }
};

pub fn parsePropertiesChanged(
    allocator: std.mem.Allocator,
    body_text: [*:0]const u8,
) (Error || error{OutOfMemory})!PropertiesChanged {
    const iface_raw = c.shell_dbus_text_tuple_get(body_text, 0) orelse return error.ParseFailed;
    defer c.shell_dbus_free_string(iface_raw);
    const iface_name = try getString(allocator, iface_raw);
    errdefer allocator.free(iface_name);

    const changed_raw = c.shell_dbus_text_tuple_get(body_text, 1) orelse return error.ParseFailed;
    defer c.shell_dbus_free_string(changed_raw);
    const changed_s = std.mem.span(changed_raw);
    const changed = try allocator.allocSentinel(u8, changed_s.len, 0);
    errdefer allocator.free(changed);
    @memcpy(changed[0..changed_s.len], changed_s);

    const inv_raw = c.shell_dbus_text_tuple_get(body_text, 2) orelse return error.ParseFailed;
    defer c.shell_dbus_free_string(inv_raw);
    const inv_s = std.mem.span(inv_raw);
    const inv = try allocator.allocSentinel(u8, inv_s.len, 0);
    errdefer allocator.free(inv);
    @memcpy(inv[0..inv_s.len], inv_s);

    return .{
        .interface_name = iface_name,
        .changed_text = changed,
        .invalidated_text = inv,
    };
}
