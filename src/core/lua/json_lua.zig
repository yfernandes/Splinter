/// Bidirectional conversion between std.json.Value and the Lua stack.
///
/// pushJsonValue  — push a json.Value as a Lua value (nil/bool/number/string/table).
/// pullJsonValue  — pull a Lua value at a stack index into a json.Value (caller owns).
///
/// Arrays are detected by checking that all keys are consecutive integers 1..n.
/// Mixed or string-keyed tables become JSON objects.
const std = @import("std");
const c = @import("vm.zig").c;

const log = std.log.scoped(.lua);
const MAX_DEPTH = 16;

pub fn pushJsonValue(L: *c.lua_State, value: std.json.Value) !void {
    return pushDepth(L, value, 0);
}

fn pushDepth(L: *c.lua_State, value: std.json.Value, depth: u8) !void {
    if (depth > MAX_DEPTH) return error.TooDeep;
    switch (value) {
        .null => c.lua_pushnil(L),
        .bool => |b| c.lua_pushboolean(L, if (b) 1 else 0),
        .integer => |i| c.lua_pushinteger(L, @intCast(i)),
        .float => |f| c.lua_pushnumber(L, @floatCast(f)),
        .number_string, .string => |s| { _ = c.lua_pushlstring(L, s.ptr, s.len); },
        .array => |arr| {
            c.lua_createtable(L, @intCast(arr.items.len), 0);
            for (arr.items, 1..) |item, i| {
                try pushDepth(L, item, depth + 1);
                c.lua_rawseti(L, -2, @intCast(i));
            }
        },
        .object => |obj| {
            c.lua_createtable(L, 0, @intCast(obj.count()));
            var it = obj.iterator();
            while (it.next()) |entry| {
                _ = c.lua_pushlstring(L, entry.key_ptr.ptr, entry.key_ptr.len);
                try pushDepth(L, entry.value_ptr.*, depth + 1);
                c.lua_rawset(L, -3);
            }
        },
    }
}

pub fn pullJsonValue(L: *c.lua_State, idx: c_int, allocator: std.mem.Allocator) !std.json.Value {
    return pullDepth(L, idx, allocator, 0);
}

fn pullDepth(L: *c.lua_State, idx: c_int, allocator: std.mem.Allocator, depth: u8) !std.json.Value {
    if (depth > MAX_DEPTH) return error.TooDeep;
    return switch (c.lua_type(L, idx)) {
        c.LUA_TNIL, c.LUA_TNONE => .null,
        c.LUA_TBOOLEAN => .{ .bool = c.lua_toboolean(L, idx) != 0 },
        c.LUA_TNUMBER => blk: {
            if (c.lua_isinteger(L, idx) != 0)
                break :blk .{ .integer = c.lua_tointegerx(L, idx, null) };
            break :blk .{ .float = @floatCast(c.lua_tonumberx(L, idx, null)) };
        },
        c.LUA_TSTRING => blk: {
            var len: usize = 0;
            const ptr = c.lua_tolstring(L, idx, &len) orelse break :blk .null;
            break :blk .{ .string = try allocator.dupe(u8, ptr[0..len]) };
        },
        c.LUA_TTABLE => try pullTable(L, idx, allocator, depth),
        else => blk: {
            log.warn("lua: unsupported type {d} skipped in JSON conversion", .{c.lua_type(L, idx)});
            break :blk .null;
        },
    };
}

fn pullTable(L: *c.lua_State, idx: c_int, allocator: std.mem.Allocator, depth: u8) (error{ TooDeep, OutOfMemory })!std.json.Value {
    const abs: c_int = if (idx < 0) c.lua_gettop(L) + idx + 1 else idx;
    const rawlen = c.lua_rawlen(L, abs);

    // Count all key-value pairs to decide array vs object.
    var total: usize = 0;
    c.lua_pushnil(L);
    while (c.lua_next(L, abs) != 0) {
        total += 1;
        c.lua_pop(L, 1);
    }

    if (rawlen > 0 and total == rawlen) {
        // Looks like a sequence (1..n consecutive integer keys).
        var arr = std.json.Array.init(allocator);
        errdefer arr.deinit();
        for (1..rawlen + 1) |i| {
            _ = c.lua_rawgeti(L, abs, @intCast(i));
            try arr.append(try pullDepth(L, -1, allocator, depth + 1));
            c.lua_pop(L, 1);
        }
        return .{ .array = arr };
    }

    // Object.
    var obj: std.json.ObjectMap = .empty;
    errdefer obj.deinit(allocator);
    c.lua_pushnil(L);
    while (c.lua_next(L, abs) != 0) {
        defer c.lua_pop(L, 1); // pop value; key stays for next iteration

        const kt = c.lua_type(L, -2);
        if (kt != c.LUA_TSTRING and kt != c.LUA_TNUMBER) continue;

        // Duplicate key before tostring (tostring on a number key rewrites it in place).
        c.lua_pushvalue(L, -2);
        var klen: usize = 0;
        const kptr = c.lua_tolstring(L, -1, &klen);
        c.lua_pop(L, 1);
        if (kptr == null) continue;

        const key = try allocator.dupe(u8, kptr[0..klen]);
        errdefer allocator.free(key);
        const val = try pullDepth(L, -1, allocator, depth + 1);
        try obj.put(allocator, key, val);
    }
    return .{ .object = obj };
}
