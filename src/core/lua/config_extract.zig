/// Extract a Config struct from a Lua table, and push a Config back as a Lua table.
///
/// extractConfig  — Lua table at stack idx → config.Config (strings from arena).
/// pushConfig     — config.Config → Lua table (used by the yaml() helper).
const std = @import("std");
const c = @import("vm.zig").c;
const config = @import("../config/config.zig");

const log = std.log.scoped(.lua);

/// Convert the Lua table at stack index `idx` to a Config.
/// All returned strings are allocated from `arena`.
pub fn extractConfig(L: *c.lua_State, idx: c_int, arena: std.mem.Allocator) !config.Config {
    if (c.lua_type(L, idx) != c.LUA_TTABLE) return error.NotATable;
    const abs: c_int = absidx(L, idx);

    var parsed = config.ParsedConfig{};

    if (getString(L, abs, "ui_path")) |s| parsed.ui_path = try arena.dupe(u8, s);

    if (getString(L, abs, "log_level")) |s| {
        parsed.log_level = std.meta.stringToEnum(config.LogLevel, s) orelse blk: {
            log.warn("lua: unknown log_level '{s}', falling back to info", .{s});
            break :blk .info;
        };
    }

    if (getSurfaces(L, abs, arena)) |s| {
        parsed.surfaces = s;
    } else |err| {
        if (err != error.FieldAbsent) return err;
    }

    return config.buildConfig(arena, parsed);
}

/// Push `cfg` as a Lua table suitable for composing or returning from shell.lua.
pub fn pushConfig(L: *c.lua_State, cfg: config.Config) void {
    c.lua_createtable(L, 0, 3);

    _ = c.lua_pushlstring(L, cfg.ui_path.ptr, cfg.ui_path.len);
    c.lua_setfield(L, -2, "ui_path");

    const lls = @tagName(cfg.log_level);
    _ = c.lua_pushlstring(L, lls.ptr, lls.len);
    c.lua_setfield(L, -2, "log_level");

    c.lua_createtable(L, @intCast(cfg.surfaces.len), 0);
    for (cfg.surfaces, 1..) |surf, i| {
        pushSurface(L, surf);
        c.lua_rawseti(L, -2, @intCast(i));
    }
    c.lua_setfield(L, -2, "surfaces");
}

// ---------------------------------------------------------------------------
// Internals
// ---------------------------------------------------------------------------

fn getSurfaces(L: *c.lua_State, table_abs: c_int, arena: std.mem.Allocator) ![]config.SurfaceConfig {
    const t = c.lua_getfield(L, table_abs, "surfaces");
    defer c.lua_pop(L, 1);
    if (t != c.LUA_TTABLE) return error.FieldAbsent;

    const n = c.lua_rawlen(L, -1);
    if (n == 0) return &.{};

    const surfaces = try arena.alloc(config.SurfaceConfig, n);
    for (0..n) |i| {
        _ = c.lua_rawgeti(L, -1, @intCast(i + 1));
        surfaces[i] = try extractSurface(L, -1, arena);
        c.lua_pop(L, 1);
    }
    return surfaces;
}

fn extractSurface(L: *c.lua_State, idx: c_int, arena: std.mem.Allocator) !config.SurfaceConfig {
    if (c.lua_type(L, idx) != c.LUA_TTABLE) return error.NotATable;
    const abs = absidx(L, idx);

    var s = config.SurfaceConfig{};

    if (getString(L, abs, "name")) |v| s.name = try arena.dupe(u8, v);
    if (getString(L, abs, "entry")) |v| s.entry = try arena.dupe(u8, v);

    if (getString(L, abs, "layer")) |v|
        s.layer = std.meta.stringToEnum(config.Layer, v) orelse s.layer;
    if (getString(L, abs, "keyboard_mode")) |v|
        s.keyboard_mode = std.meta.stringToEnum(config.KeyboardMode, v) orelse s.keyboard_mode;

    s.anchor_left = getBool(L, abs, "anchor_left", s.anchor_left);
    s.anchor_right = getBool(L, abs, "anchor_right", s.anchor_right);
    s.anchor_top = getBool(L, abs, "anchor_top", s.anchor_top);
    s.anchor_bottom = getBool(L, abs, "anchor_bottom", s.anchor_bottom);

    s.width = @intCast(getInt(L, abs, "width", s.width));
    s.height = @intCast(getInt(L, abs, "height", s.height));
    s.exclusive_zone = @intCast(getInt(L, abs, "exclusive_zone", s.exclusive_zone));

    // monitors: optional string array
    const mt = c.lua_getfield(L, abs, "monitors");
    defer c.lua_pop(L, 1);
    if (mt == c.LUA_TTABLE) {
        const n = c.lua_rawlen(L, -1);
        if (n > 0) {
            const mons = try arena.alloc([]const u8, n);
            for (0..n) |i| {
                _ = c.lua_rawgeti(L, -1, @intCast(i + 1));
                var mlen: usize = 0;
                const mptr = c.lua_tolstring(L, -1, &mlen);
                c.lua_pop(L, 1);
                mons[i] = if (mptr) |p| try arena.dupe(u8, p[0..mlen]) else "";
            }
            s.monitors = mons;
        }
    }

    return s;
}

fn pushSurface(L: *c.lua_State, s: config.SurfaceConfig) void {
    c.lua_createtable(L, 0, 12);

    _ = c.lua_pushlstring(L, s.name.ptr, s.name.len);
    c.lua_setfield(L, -2, "name");
    _ = c.lua_pushlstring(L, s.entry.ptr, s.entry.len);
    c.lua_setfield(L, -2, "entry");

    const ls = @tagName(s.layer);
    _ = c.lua_pushlstring(L, ls.ptr, ls.len);
    c.lua_setfield(L, -2, "layer");
    const kms = @tagName(s.keyboard_mode);
    _ = c.lua_pushlstring(L, kms.ptr, kms.len);
    c.lua_setfield(L, -2, "keyboard_mode");

    c.lua_pushboolean(L, if (s.anchor_left) 1 else 0);
    c.lua_setfield(L, -2, "anchor_left");
    c.lua_pushboolean(L, if (s.anchor_right) 1 else 0);
    c.lua_setfield(L, -2, "anchor_right");
    c.lua_pushboolean(L, if (s.anchor_top) 1 else 0);
    c.lua_setfield(L, -2, "anchor_top");
    c.lua_pushboolean(L, if (s.anchor_bottom) 1 else 0);
    c.lua_setfield(L, -2, "anchor_bottom");

    c.lua_pushinteger(L, s.width);
    c.lua_setfield(L, -2, "width");
    c.lua_pushinteger(L, s.height);
    c.lua_setfield(L, -2, "height");
    c.lua_pushinteger(L, s.exclusive_zone);
    c.lua_setfield(L, -2, "exclusive_zone");

    if (s.monitors) |mons| {
        c.lua_createtable(L, @intCast(mons.len), 0);
        for (mons, 1..) |m, i| {
            _ = c.lua_pushlstring(L, m.ptr, m.len);
            c.lua_rawseti(L, -2, @intCast(i));
        }
        c.lua_setfield(L, -2, "monitors");
    }
}

// ---------------------------------------------------------------------------
// Table field helpers
// ---------------------------------------------------------------------------

fn getString(L: *c.lua_State, table_abs: c_int, field: [*:0]const u8) ?[]const u8 {
    const t = c.lua_getfield(L, table_abs, field);
    defer c.lua_pop(L, 1);
    if (t != c.LUA_TSTRING) return null;
    var len: usize = 0;
    const ptr = c.lua_tolstring(L, -1, &len) orelse return null;
    return ptr[0..len];
}

fn getBool(L: *c.lua_State, table_abs: c_int, field: [*:0]const u8, default: bool) bool {
    const t = c.lua_getfield(L, table_abs, field);
    defer c.lua_pop(L, 1);
    if (t != c.LUA_TBOOLEAN) return default;
    return c.lua_toboolean(L, -1) != 0;
}

fn getInt(L: *c.lua_State, table_abs: c_int, field: [*:0]const u8, default: anytype) c.lua_Integer {
    const t = c.lua_getfield(L, table_abs, field);
    defer c.lua_pop(L, 1);
    if (t != c.LUA_TNUMBER) return @intCast(default);
    return c.lua_tointegerx(L, -1, null);
}

fn absidx(L: *c.lua_State, idx: c_int) c_int {
    return if (idx < 0) c.lua_gettop(L) + idx + 1 else idx;
}
