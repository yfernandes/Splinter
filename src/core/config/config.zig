const std = @import("std");
const builtin = @import("builtin");
const Yaml = @import("yaml").Yaml;

const log = std.log.scoped(.config);

pub const LogLevel = enum { debug, info, warn, err };

// Integer values match GtkLayerShellLayer enum order.
pub const Layer = enum(i32) {
    background = 0,
    bottom = 1,
    top = 2,
    overlay = 3,
};

// Integer values match GtkLayerShellKeyboardMode enum order.
pub const KeyboardMode = enum(i32) {
    none = 0,
    exclusive = 1,
    on_demand = 2,
};

pub const PluginChannelsConfig = struct {
    events: ?[]const []const u8 = null,
    commands: ?[]const []const u8 = null,
};

pub const PluginConfig = struct {
    name: []const u8,
    binary: []const u8,
    args: ?[]const []const u8 = null,
    min_core_version: u32 = 1,
    channels: PluginChannelsConfig = .{},
    subscribe: ?[]const []const u8 = null,
    restart_on_exit: bool = true,
};

pub const SurfaceConfig = struct {
    name: []const u8 = "bar",
    entry: []const u8 = "index.html",
    singleton: bool = false,
    layer: Layer = .top,
    anchor_left: bool = true,
    anchor_right: bool = true,
    anchor_top: bool = false,
    anchor_bottom: bool = true,
    width: u32 = 0,
    height: u32 = 40,
    exclusive_zone: i32 = 40,
    keyboard_mode: KeyboardMode = .none,
    passthrough_input: bool = false,
    transparent_surface: bool = false,
    low_memory_webkit: bool = false,
    input_region_x: i32 = 0,
    input_region_y: i32 = 0,
    input_region_width: u32 = 0,
    input_region_height: u32 = 0,
    // null = all monitors; otherwise filter by connector name.
    monitors: ?[]const []const u8 = null,
};

pub const Config = struct {
    ui_path: []const u8, // always absolute
    log_level: LogLevel,
    surfaces: []const SurfaceConfig,
    plugins: []const PluginConfig,
};

// Shape zig-yaml parses into; field names must match YAML keys.
// pub so the Lua config extractor can build a ParsedConfig and call buildConfig.
pub const ParsedConfig = struct {
    ui_path: []const u8 = "shell",
    log_level: LogLevel = .info,
    // When absent, a single default bar surface is synthesised.
    surfaces: ?[]const SurfaceConfig = null,
    plugins: ?[]const PluginConfig = null,
};

/// Compute the XDG config path from env var strings.
/// Returns null if neither xdg nor home is set.
/// Caller owns the returned string (allocated from arena).
pub fn configPath(arena: std.mem.Allocator, xdg: ?[]const u8, home: ?[]const u8) !?[]const u8 {
    if (xdg) |x| return try std.fs.path.join(arena, &.{ x, "zig-shell", "config.yaml" });
    if (home) |h| return try std.fs.path.join(arena, &.{ h, ".config", "zig-shell", "config.yaml" });
    return null;
}

/// Parse config from a YAML source string.
/// Config strings are allocated from arena and live as long as it does.
pub fn loadFromSource(arena: std.mem.Allocator, source: []const u8) !Config {
    // Separate temp arena for the YAML parse tree so deinit doesn't fight arena.
    var tmp = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer tmp.deinit();
    const gpa = tmp.allocator();

    var doc: Yaml = .{ .source = source };
    defer doc.deinit(gpa);

    // loadFromSource is side-effect-free: no logging, just return errors.
    // Callers that have a file path (loadFromPath) handle error reporting.
    try doc.load(gpa);

    // An empty YAML file produces zero documents; treat that as all-defaults.
    if (doc.docs.items.len == 0) return buildConfig(arena, .{});

    const parsed = try doc.parse(arena, ParsedConfig);

    return buildConfig(arena, parsed);
}

/// Load config from an explicit file path, or defaults when path is null.
/// Config strings are allocated from arena.
pub fn loadFromPath(arena: std.mem.Allocator, path: ?[]const u8) !Config {
    const p = path orelse return buildConfig(arena, .{});

    // Temp arena just for the raw file bytes; freed when we return.
    var src_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer src_arena.deinit();

    const source = readFile(src_arena.allocator(), p) catch |err| switch (err) {
        error.FileNotFound => return buildConfig(arena, .{}),
        else => {
            log.err("cannot read {s}: {s}", .{ p, @errorName(err) });
            return err;
        },
    };

    return loadFromSource(arena, source) catch |err| {
        log.err("{s}: {s}", .{ p, @errorName(err) });
        return err;
    };
}

/// Load config from the XDG path resolved via environment variables.
/// Requires libc (the production binary always links it via zig cc + pkg-config).
/// Config strings are allocated from arena and live as long as it does.
pub fn load(arena: std.mem.Allocator) !Config {
    // Without libc there is no getenv; fall back to defaults.
    // In practice the main binary always links libc via zig cc + pkg-config.
    if (comptime !builtin.link_libc) return loadFromPath(arena, null);

    const xdg = if (std.c.getenv("XDG_CONFIG_HOME")) |v| std.mem.span(v) else null;
    const home = if (std.c.getenv("HOME")) |v| std.mem.span(v) else null;
    const path = try configPath(arena, xdg, home);
    return loadFromPath(arena, path);
}

/// Compute the XDG config path for shell.lua (parallel to configPath for config.yaml).
/// Returns null if neither xdg nor home is set.
pub fn luaConfigPath(arena: std.mem.Allocator, xdg: ?[]const u8, home: ?[]const u8) !?[]const u8 {
    if (xdg) |x| return try std.fs.path.join(arena, &.{ x, "zig-shell", "shell.lua" });
    if (home) |h| return try std.fs.path.join(arena, &.{ h, ".config", "zig-shell", "shell.lua" });
    return null;
}

const default_surface: SurfaceConfig = .{};

pub fn buildConfig(arena: std.mem.Allocator, parsed: ParsedConfig) !Config {
    const surfaces = if (parsed.surfaces) |s| s else blk: {
        const arr = try arena.alloc(SurfaceConfig, 1);
        arr[0] = default_surface;
        break :blk arr;
    };
    return Config{
        .ui_path = try resolveUiPath(arena, parsed.ui_path),
        .log_level = parsed.log_level,
        .surfaces = surfaces,
        .plugins = parsed.plugins orelse &.{},
    };
}

fn resolveUiPath(arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    if (std.fs.path.isAbsolute(path)) return arena.dupe(u8, path);
    // std.fs.path.resolve no longer fetches CWD in Zig 0.16; use the syscall directly.
    // Wayland-only target means Linux always.
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const raw = std.os.linux.getcwd(&buf, buf.len);
    const raw_signed = @as(isize, @bitCast(raw));
    if (raw_signed <= 1) return arena.dupe(u8, path); // fallback: can't determine CWD
    const cwd = buf[0..@as(usize, @intCast(raw_signed)) - 1]; // strip null terminator
    return std.fs.path.join(arena, &.{ cwd, path });
}

fn readFile(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    const fd = try std.posix.openat(std.posix.AT.FDCWD, path, .{ .ACCMODE = .RDONLY }, 0);
    defer std.Io.Threaded.closeFd(fd);

    var list: std.ArrayList(u8) = .empty;
    errdefer list.deinit(allocator);

    var buf: [4096]u8 = undefined;
    while (true) {
        const n = try std.posix.read(fd, &buf);
        if (n == 0) break;
        if (list.items.len + n > 1 << 20) return error.FileTooLarge;
        try list.appendSlice(allocator, buf[0..n]);
    }
    return list.toOwnedSlice(allocator);
}
