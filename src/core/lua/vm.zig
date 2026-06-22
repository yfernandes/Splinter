const std = @import("std");

pub const c = @cImport({
    @cInclude("lua5.4/lua.h");
    @cInclude("lua5.4/lualib.h");
    @cInclude("lua5.4/lauxlib.h");
});

const log = std.log.scoped(.lua);

pub const Vm = struct {
    L: *c.lua_State,

    pub fn init() !Vm {
        const L = c.luaL_newstate() orelse return error.InitFailed;
        return .{ .L = L };
    }

    pub fn deinit(self: *Vm) void {
        c.lua_close(self.L);
    }

    /// Open standard libs, then nil out the dangerous modules.
    pub fn openSafeLibs(self: *Vm) void {
        c.luaL_openlibs(self.L);
        const banned = [_][*:0]const u8{ "os", "io", "package", "debug" };
        for (banned) |name| {
            c.lua_pushnil(self.L);
            c.lua_setglobal(self.L, name);
        }
    }

    /// Register `name` as a Lua global that is a C closure with `ctx` as its
    /// sole upvalue (accessible inside `f` via lua_upvalueindex(1)).
    pub fn pushClosure(self: *Vm, name: [*:0]const u8, f: c.lua_CFunction, ctx: *anyopaque) void {
        c.lua_pushlightuserdata(self.L, ctx);
        c.lua_pushcclosure(self.L, f, 1);
        c.lua_setglobal(self.L, name);
    }

    /// Load and execute a Lua file; leaves `nresults` values on the stack.
    /// On any error the message (with traceback) is logged and an error is returned.
    pub fn evalFile(self: *Vm, path: [*:0]const u8, nresults: c_int) !void {
        // Push a message-handler that appends a stack traceback.
        c.lua_pushcfunction(self.L, luaTraceback);
        const msgh = c.lua_gettop(self.L);

        if (c.luaL_loadfilex(self.L, path, null) != c.LUA_OK) {
            const msg = c.lua_tolstring(self.L, -1, null);
            log.err("{s}", .{if (msg) |m| std.mem.span(m) else "(load error)"});
            c.lua_settop(self.L, 0);
            return error.LoadError;
        }

        if (c.lua_pcallk(self.L, 0, nresults, msgh, 0, null) != c.LUA_OK) {
            const msg = c.lua_tolstring(self.L, -1, null);
            log.err("{s}", .{if (msg) |m| std.mem.span(m) else "(runtime error)"});
            c.lua_settop(self.L, 0);
            return error.RuntimeError;
        }

        // Remove the handler from below the results.
        c.lua_remove(self.L, msgh);
    }

    /// Call the Lua function currently on top of the stack (with `nargs` args
    /// already pushed above it).  On error, logs and returns error.RuntimeError.
    pub fn pcall(self: *Vm, nargs: c_int, nresults: c_int) !void {
        if (c.lua_pcallk(self.L, nargs, nresults, 0, 0, null) != c.LUA_OK) {
            const msg = c.lua_tolstring(self.L, -1, null);
            log.err("lua callback error: {s}", .{if (msg) |m| std.mem.span(m) else "(error)"});
            c.lua_pop(self.L, 1);
            return error.RuntimeError;
        }
    }
};

// ---------------------------------------------------------------------------
// Helpers used by Lua C callbacks throughout this package.
// ---------------------------------------------------------------------------

/// Push a Zig error message and call lua_error (which longjmps — noreturn).
pub fn throwError(L: ?*c.lua_State, msg: []const u8) noreturn {
    _ = c.lua_pushlstring(L, msg.ptr, msg.len);
    _ = c.lua_error(L);
    unreachable;
}

/// Retrieve the *T upvalue stored at upvalue index 1 in a Lua C closure.
pub fn upvalueCtx(comptime T: type, L: ?*c.lua_State) *T {
    return @ptrCast(@alignCast(c.lua_touserdata(L, c.lua_upvalueindex(1))));
}

fn luaTraceback(L: ?*c.lua_State) callconv(.c) c_int {
    const msg = c.lua_tolstring(L, 1, null);
    c.luaL_traceback(L, L, msg, 1);
    return 1;
}
