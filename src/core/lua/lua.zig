/// Embedded Lua VM for shell.lua programmatic config (M10-T01).
///
/// Usage from main.zig:
///
///   const lua = @import("core/lua/lua.zig");
///   ...
///   var rt = try lua.LuaRuntime.init(allocator, &broker);
///   // defer rt.deinit();
///   const cfg = try rt.loadConfig(arena, lua_path_z);
///   rt.wireSubscriptions() catch ...;   // register with broker after services start
///
/// Lua API exposed to shell.lua:
///   config(table)             — provide daemon config (alternative to return)
///   yaml(path) → table        — load a YAML config fragment via the daemon loader
///   state.get(channel) → any  — read the last cached broker value for a channel
///   subscribe(channel, fn)    — register a callback for broker events
///   command(channel, args) → any — dispatch a broker command synchronously
///
/// Sandboxing: os, io, package, debug are removed from the Lua state.
const std = @import("std");
const vm_mod = @import("vm.zig");
const Vm = vm_mod.Vm;
const c = vm_mod.c;
const json_lua = @import("json_lua.zig");
const config_extract = @import("config_extract.zig");
const config = @import("../config/config.zig");
const broker_mod = @import("../ipc/broker.zig");

const log = std.log.scoped(.lua);

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

pub const LuaRuntime = struct {
    vm: Vm,
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    subscriptions: std.ArrayList(Subscription),
    config_ref: c_int,
    /// Stable self-pointer passed as upvalue to all Lua C callbacks.
    ctx: ApiCtx,

    const Subscription = struct {
        channel: []const u8,
        lua_ref: c_int,
    };

    /// Heap-allocate and initialise.  The returned pointer is stable; Lua C
    /// callbacks capture it as a lightuserdata upvalue.
    pub fn init(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !*LuaRuntime {
        const self = try allocator.create(LuaRuntime);
        self.* = .{
            .vm = try Vm.init(),
            .allocator = allocator,
            .broker = broker,
            .subscriptions = .empty,
            .config_ref = c.LUA_NOREF,
            .ctx = undefined,
        };
        self.ctx = .{ .rt = self };
        return self;
    }

    pub fn deinit(self: *LuaRuntime) void {
        for (self.subscriptions.items) |sub| {
            self.allocator.free(sub.channel);
            c.luaL_unref(self.vm.L, c.LUA_REGISTRYINDEX, sub.lua_ref);
        }
        self.subscriptions.deinit(self.allocator);
        if (self.config_ref != c.LUA_NOREF)
            c.luaL_unref(self.vm.L, c.LUA_REGISTRYINDEX, self.config_ref);
        self.vm.deinit();
        self.allocator.destroy(self);
    }

    /// Evaluate `path` (null-terminated) as shell.lua.
    /// Returns the Config produced by either a returned table or a config() call.
    /// All Config strings are allocated from `arena`.
    pub fn loadConfig(self: *LuaRuntime, arena: std.mem.Allocator, path: [*:0]const u8) !config.Config {
        self.vm.openSafeLibs();
        self.registerApi();

        try self.vm.evalFile(path, 1);

        // Pattern 1: returned table.
        if (c.lua_type(self.vm.L, -1) == c.LUA_TTABLE) {
            const cfg = try config_extract.extractConfig(self.vm.L, -1, arena);
            c.lua_pop(self.vm.L, 1);
            return cfg;
        }
        c.lua_pop(self.vm.L, 1);

        // Pattern 2: config(table) call.
        if (self.config_ref != c.LUA_NOREF) {
            _ = c.lua_rawgeti(self.vm.L, c.LUA_REGISTRYINDEX, self.config_ref);
            const cfg = try config_extract.extractConfig(self.vm.L, -1, arena);
            c.lua_pop(self.vm.L, 1);
            return cfg;
        }

        return error.NoConfigProvided;
    }

    /// Register all pending subscribe() channels as local broker subscriptions.
    /// Call this after services have registered their broker channels.
    pub fn wireSubscriptions(self: *LuaRuntime) !void {
        for (self.subscriptions.items) |sub| {
            try self.broker.subscribeLocal(sub.channel, @ptrCast(self), onBrokerEvent);
        }
    }

    // ---------------------------------------------------------------------------
    // Broker local-subscription callback
    // ---------------------------------------------------------------------------

    fn onBrokerEvent(ctx_ptr: *anyopaque, channel: []const u8, payload: std.json.Value) void {
        const self: *LuaRuntime = @ptrCast(@alignCast(ctx_ptr));
        for (self.subscriptions.items) |sub| {
            if (!broker_mod.matches(sub.channel, channel)) continue;
            _ = c.lua_rawgeti(self.vm.L, c.LUA_REGISTRYINDEX, sub.lua_ref);
            json_lua.pushJsonValue(self.vm.L, payload) catch {
                c.lua_pop(self.vm.L, 1); // pop function
                log.warn("lua subscribe({s}): failed to convert payload", .{channel});
                continue;
            };
            self.vm.pcall(1, 0) catch {};
        }
    }

    // ---------------------------------------------------------------------------
    // Lua API registration
    // ---------------------------------------------------------------------------

    fn registerApi(self: *LuaRuntime) void {
        const ctx: *anyopaque = @ptrCast(&self.ctx);
        self.vm.pushClosure("config", luaConfig, ctx);
        self.vm.pushClosure("yaml", luaYaml, ctx);
        self.vm.pushClosure("subscribe", luaSubscribe, ctx);
        self.vm.pushClosure("command", luaCommand, ctx);

        // state = { get = fn }
        c.lua_createtable(self.vm.L, 0, 1);
        c.lua_pushlightuserdata(self.vm.L, ctx);
        c.lua_pushcclosure(self.vm.L, luaStateGet, 1);
        c.lua_setfield(self.vm.L, -2, "get");
        c.lua_setglobal(self.vm.L, "state");
    }
};

// ---------------------------------------------------------------------------
// Upvalue context (stable pointer captured by every Lua C closure)
// ---------------------------------------------------------------------------

const ApiCtx = struct {
    rt: *LuaRuntime,
};

// ---------------------------------------------------------------------------
// Lua C callbacks
// ---------------------------------------------------------------------------

/// config(table) — explicitly set the daemon config.  Alternative to returning
/// the table from the script (for multi-statement shell.lua files).
fn luaConfig(L: ?*c.lua_State) callconv(.c) c_int {
    const rt = vm_mod.upvalueCtx(ApiCtx, L).rt;
    if (c.lua_type(L, 1) != c.LUA_TTABLE)
        vm_mod.throwError(L, "config: argument must be a table");

    // Stow the table in the Lua registry so loadConfig can retrieve it.
    c.lua_pushvalue(L, 1);
    if (rt.config_ref != c.LUA_NOREF)
        c.luaL_unref(L, c.LUA_REGISTRYINDEX, rt.config_ref);
    rt.config_ref = c.luaL_ref(L, c.LUA_REGISTRYINDEX);
    return 0;
}

/// yaml(path) → table — load a YAML config fragment with the daemon YAML loader
/// and return it as a Lua table.
fn luaYaml(L: ?*c.lua_State) callconv(.c) c_int {
    const rt = vm_mod.upvalueCtx(ApiCtx, L).rt;
    var plen: usize = 0;
    const pptr = c.lua_tolstring(L, 1, &plen) orelse
        vm_mod.throwError(L, "yaml: path argument required");

    yamlImpl(rt, L.?, pptr[0..plen]) catch |err|
        vm_mod.throwError(L, @errorName(err));
    return 1;
}

fn yamlImpl(rt: *LuaRuntime, L: *c.lua_State, path: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(rt.allocator);
    defer arena.deinit();

    const path_z = try arena.allocator().dupeZ(u8, path);
    const cfg = try config.loadFromPath(arena.allocator(), path_z);
    // pushConfig copies all strings into the Lua state; deinit the arena after.
    config_extract.pushConfig(L, cfg);
}

/// state.get(channel) → value  — return the last broker-published value for
/// `channel`, or nil if no value has been published yet.
fn luaStateGet(L: ?*c.lua_State) callconv(.c) c_int {
    const rt = vm_mod.upvalueCtx(ApiCtx, L).rt;
    var clen: usize = 0;
    const cptr = c.lua_tolstring(L, 1, &clen) orelse
        vm_mod.throwError(L, "state.get: channel argument required");
    const channel = cptr[0..clen];

    const json_str = rt.broker.getLastValue(channel) orelse {
        c.lua_pushnil(L);
        return 1;
    };

    var arena = std.heap.ArenaAllocator.init(rt.allocator);
    defer arena.deinit();

    const parsed = std.json.parseFromSlice(
        std.json.Value,
        arena.allocator(),
        json_str,
        .{},
    ) catch {
        c.lua_pushnil(L);
        return 1;
    };
    defer parsed.deinit();

    json_lua.pushJsonValue(L.?, parsed.value) catch {
        c.lua_pushnil(L);
    };
    return 1;
}

/// subscribe(channel, fn) — register `fn` to be called when the broker
/// publishes an event on `channel`.  Callbacks run on the GLib main thread.
fn luaSubscribe(L: ?*c.lua_State) callconv(.c) c_int {
    const rt = vm_mod.upvalueCtx(ApiCtx, L).rt;

    var clen: usize = 0;
    const cptr = c.lua_tolstring(L, 1, &clen) orelse
        vm_mod.throwError(L, "subscribe: channel argument required");
    if (c.lua_type(L, 2) != c.LUA_TFUNCTION)
        vm_mod.throwError(L, "subscribe: second argument must be a function");

    const channel = rt.allocator.dupe(u8, cptr[0..clen]) catch
        vm_mod.throwError(L, "subscribe: out of memory");
    errdefer rt.allocator.free(channel);  // won't run after lua_error but guards dupe above

    c.lua_pushvalue(L, 2);
    const ref = c.luaL_ref(L, c.LUA_REGISTRYINDEX);

    rt.subscriptions.append(rt.allocator, .{ .channel = channel, .lua_ref = ref }) catch
        vm_mod.throwError(L, "subscribe: out of memory");

    return 0;
}

/// command(channel, args_table) → reply_table  — dispatch a broker command
/// synchronously and return the reply as a Lua table.
fn luaCommand(L: ?*c.lua_State) callconv(.c) c_int {
    const rt = vm_mod.upvalueCtx(ApiCtx, L).rt;

    var clen: usize = 0;
    const cptr = c.lua_tolstring(L, 1, &clen) orelse
        vm_mod.throwError(L, "command: channel argument required");
    const channel = cptr[0..clen];

    commandImpl(rt, L.?, channel, 2) catch |err|
        vm_mod.throwError(L, @errorName(err));
    return 1;
}

fn commandImpl(rt: *LuaRuntime, L: *c.lua_State, channel: []const u8, args_idx: c_int) !void {
    var arena = std.heap.ArenaAllocator.init(rt.allocator);
    defer arena.deinit();

    const payload = if (c.lua_type(L, args_idx) == c.LUA_TTABLE)
        try json_lua.pullJsonValue(L, args_idx, arena.allocator())
    else
        std.json.Value.null;

    const reply = try rt.broker.dispatchCommandSync(channel, payload, arena.allocator());
    // pushJsonValue copies all strings; arena freed after.
    try json_lua.pushJsonValue(L, reply);
}
