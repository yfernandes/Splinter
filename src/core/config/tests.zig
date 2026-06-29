const std = @import("std");
const config = @import("config.zig");

test "defaults when no path given" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromPath(arena.allocator(), null);

    try std.testing.expectEqual(.info, cfg.log_level);
    try std.testing.expectEqual(1, cfg.surfaces.len);
    try std.testing.expectEqual(40, cfg.surfaces[0].height);
    try std.testing.expectEqual(.top, cfg.surfaces[0].layer);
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

test "parse full YAML config with surfaces list" {
    const yaml =
        \\ui_path: /opt/zig-shell/ui
        \\log_level: debug
        \\surfaces:
        \\  - name: bar
        \\    entry: bar.html
        \\    singleton: true
        \\    layer: top
        \\    anchor_left: true
        \\    anchor_right: true
        \\    anchor_bottom: true
        \\    anchor_top: false
        \\    height: 40
        \\    exclusive_zone: 40
        \\    keyboard_mode: none
        \\    transparent_surface: true
        \\    low_memory_webkit: true
        \\    input_region_width: 64
        \\    input_region_height: 0
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromSource(arena.allocator(), yaml);

    try std.testing.expectEqualStrings("/opt/zig-shell/ui", cfg.ui_path);
    try std.testing.expectEqual(.debug, cfg.log_level);
    try std.testing.expectEqual(1, cfg.surfaces.len);
    try std.testing.expectEqualStrings("bar", cfg.surfaces[0].name);
    try std.testing.expectEqualStrings("bar.html", cfg.surfaces[0].entry);
    try std.testing.expectEqual(true, cfg.surfaces[0].singleton);
    try std.testing.expectEqual(.top, cfg.surfaces[0].layer);
    try std.testing.expectEqual(true, cfg.surfaces[0].anchor_left);
    try std.testing.expectEqual(true, cfg.surfaces[0].anchor_right);
    try std.testing.expectEqual(false, cfg.surfaces[0].anchor_top);
    try std.testing.expectEqual(true, cfg.surfaces[0].anchor_bottom);
    try std.testing.expectEqual(40, cfg.surfaces[0].height);
    try std.testing.expectEqual(40, cfg.surfaces[0].exclusive_zone);
    try std.testing.expectEqual(.none, cfg.surfaces[0].keyboard_mode);
    try std.testing.expectEqual(true, cfg.surfaces[0].transparent_surface);
    try std.testing.expectEqual(true, cfg.surfaces[0].low_memory_webkit);
    try std.testing.expectEqual(64, cfg.surfaces[0].input_region_width);
    try std.testing.expectEqual(0, cfg.surfaces[0].input_region_height);
    try std.testing.expect(cfg.surfaces[0].monitors == null);
}

test "surfaces with monitor filter" {
    const yaml =
        \\surfaces:
        \\  - name: bar
        \\    monitors:
        \\      - DP-1
        \\      - HDMI-A-1
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromSource(arena.allocator(), yaml);

    try std.testing.expectEqual(1, cfg.surfaces.len);
    const mons = cfg.surfaces[0].monitors.?;
    try std.testing.expectEqual(2, mons.len);
    try std.testing.expectEqualStrings("DP-1", mons[0]);
    try std.testing.expectEqualStrings("HDMI-A-1", mons[1]);
}

test "absent surfaces key synthesises single default bar surface" {
    const yaml = "log_level: warn\n";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const cfg = try config.loadFromSource(arena.allocator(), yaml);

    try std.testing.expectEqual(.warn, cfg.log_level);
    try std.testing.expectEqual(1, cfg.surfaces.len);
    try std.testing.expectEqualStrings("bar", cfg.surfaces[0].name);
    try std.testing.expectEqual(40, cfg.surfaces[0].height);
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
    try std.testing.expectEqual(1, cfg.surfaces.len);
    try std.testing.expectEqual(40, cfg.surfaces[0].height);
}
