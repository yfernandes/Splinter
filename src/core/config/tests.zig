const std = @import("std");
const config = @import("config.zig");

test "defaults when no path given" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromPath(arena.allocator(), null);

    try std.testing.expectEqual(.info, cfg.log_level);
    try std.testing.expectEqual(32, cfg.bar.height);
    try std.testing.expect(cfg.bar.monitor == null);
    try std.testing.expect(std.fs.path.isAbsolute(cfg.ui_path));
}

test "configPath XDG_CONFIG_HOME takes priority" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const path = try config.configPath(arena.allocator(), "/run/user/1000", "/home/user");
    try std.testing.expectEqualStrings("/run/user/1000/zig-shell/config.yaml", path.?);
}

test "configPath falls back to HOME" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const path = try config.configPath(arena.allocator(), null, "/home/user");
    try std.testing.expectEqualStrings("/home/user/.config/zig-shell/config.yaml", path.?);
}

test "configPath null when no env set" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const path = try config.configPath(arena.allocator(), null, null);
    try std.testing.expect(path == null);
}

test "parse full YAML config" {
    const yaml =
        \\ui_path: /opt/zig-shell/ui
        \\log_level: debug
        \\bar:
        \\  height: 40
        \\  monitor: DP-1
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromSource(arena.allocator(), yaml);

    try std.testing.expectEqualStrings("/opt/zig-shell/ui", cfg.ui_path);
    try std.testing.expectEqual(.debug, cfg.log_level);
    try std.testing.expectEqual(40, cfg.bar.height);
    try std.testing.expectEqualStrings("DP-1", cfg.bar.monitor.?);
}

test "missing optional fields use struct defaults" {
    const yaml = "log_level: warn\n";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromSource(arena.allocator(), yaml);

    try std.testing.expectEqual(.warn, cfg.log_level);
    try std.testing.expectEqual(32, cfg.bar.height);
    try std.testing.expect(cfg.bar.monitor == null);
}

test "relative ui_path is resolved to absolute" {
    const yaml = "ui_path: relative/ui\n";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromSource(arena.allocator(), yaml);

    try std.testing.expect(std.fs.path.isAbsolute(cfg.ui_path));
}

test "malformed YAML returns ParseFailure" {
    const bad = ": invalid: [yaml\n";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    try std.testing.expectError(
        error.ParseFailure,
        config.loadFromSource(arena.allocator(), bad),
    );
}

test "empty YAML uses all defaults" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromSource(arena.allocator(), "");

    try std.testing.expectEqual(.info, cfg.log_level);
    try std.testing.expectEqual(32, cfg.bar.height);
    try std.testing.expect(cfg.bar.monitor == null);
}
