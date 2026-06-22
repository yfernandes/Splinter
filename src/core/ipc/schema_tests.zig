const std = @import("std");
const schema = @import("schema.zig");

const validateEventPayload = schema.validateEventPayload;
const validateCommandPayload = schema.validateCommandPayload;
const validateReplyPayload = schema.validateReplyPayload;

test "schema validates hyprland.workspaces list payload" {
    var ws_item: std.json.ObjectMap = .empty;
    defer ws_item.deinit(std.testing.allocator);
    try ws_item.put(std.testing.allocator, "id", .{ .integer = 1 });
    try ws_item.put(std.testing.allocator, "name", .{ .string = "1" });
    try ws_item.put(std.testing.allocator, "monitor", .{ .string = "DP-1" });
    try ws_item.put(std.testing.allocator, "windows", .{ .integer = 2 });
    try ws_item.put(std.testing.allocator, "active", .{ .bool = true });

    var arr: std.json.Array = .init(std.testing.allocator);
    defer arr.deinit();
    try arr.append(.{ .object = ws_item });

    var root: std.json.ObjectMap = .empty;
    defer root.deinit(std.testing.allocator);
    try root.put(std.testing.allocator, "workspaces", .{ .array = arr });

    try validateEventPayload(std.testing.allocator, "hyprland.workspaces", .{ .object = root });

    // Missing required field -> InvalidPayload
    var empty: std.json.ObjectMap = .empty;
    defer empty.deinit(std.testing.allocator);
    try std.testing.expectError(
        error.InvalidPayload,
        validateEventPayload(std.testing.allocator, "hyprland.workspaces", .{ .object = empty }),
    );

    // Unknown channel -> UnknownChannel
    try std.testing.expectError(
        error.UnknownChannel,
        validateEventPayload(std.testing.allocator, "hyprland.unknown", .{ .object = root }),
    );
}

test "schema validates hyprland.activeworkspace payload" {
    var obj: std.json.ObjectMap = .empty;
    defer obj.deinit(std.testing.allocator);
    try obj.put(std.testing.allocator, "id", .{ .integer = 3 });
    try obj.put(std.testing.allocator, "name", .{ .string = "3" });
    try obj.put(std.testing.allocator, "monitor", .{ .string = "DP-1" });
    try validateEventPayload(std.testing.allocator, "hyprland.activeworkspace", .{ .object = obj });
}

test "schema validates hyprland.clients list payload" {
    var item: std.json.ObjectMap = .empty;
    defer item.deinit(std.testing.allocator);
    try item.put(std.testing.allocator, "address", .{ .string = "0xdeadbeef" });
    try item.put(std.testing.allocator, "class", .{ .string = "kitty" });
    try item.put(std.testing.allocator, "title", .{ .string = "tmux" });
    try item.put(std.testing.allocator, "workspaceId", .{ .integer = 1 });
    try item.put(std.testing.allocator, "workspaceName", .{ .string = "1" });

    var arr: std.json.Array = .init(std.testing.allocator);
    defer arr.deinit();
    try arr.append(.{ .object = item });

    var root: std.json.ObjectMap = .empty;
    defer root.deinit(std.testing.allocator);
    try root.put(std.testing.allocator, "clients", .{ .array = arr });

    try validateEventPayload(std.testing.allocator, "hyprland.clients", .{ .object = root });
}

test "schema validates hyprland.monitors list payload" {
    var item: std.json.ObjectMap = .empty;
    defer item.deinit(std.testing.allocator);
    try item.put(std.testing.allocator, "id", .{ .integer = 0 });
    try item.put(std.testing.allocator, "name", .{ .string = "DP-1" });
    try item.put(std.testing.allocator, "activeWorkspaceId", .{ .integer = 1 });
    try item.put(std.testing.allocator, "activeWorkspaceName", .{ .string = "1" });
    try item.put(std.testing.allocator, "focused", .{ .bool = true });

    var arr: std.json.Array = .init(std.testing.allocator);
    defer arr.deinit();
    try arr.append(.{ .object = item });

    var root: std.json.ObjectMap = .empty;
    defer root.deinit(std.testing.allocator);
    try root.put(std.testing.allocator, "monitors", .{ .array = arr });

    try validateEventPayload(std.testing.allocator, "hyprland.monitors", .{ .object = root });
}

test "schema validates hyprland.activewindow payload" {
    var obj: std.json.ObjectMap = .empty;
    defer obj.deinit(std.testing.allocator);
    try obj.put(std.testing.allocator, "class", .{ .string = "firefox" });
    try obj.put(std.testing.allocator, "title", .{ .string = "GitHub" });
    try validateEventPayload(std.testing.allocator, "hyprland.activewindow", .{ .object = obj });
}

test "schema validates power payloads and profile command" {
    var battery: std.json.ObjectMap = .empty;
    defer battery.deinit(std.testing.allocator);
    try battery.put(std.testing.allocator, "present", .{ .bool = true });
    try battery.put(std.testing.allocator, "state", .{ .string = "discharging" });
    try battery.put(std.testing.allocator, "percent", .{ .float = 0.42 });
    try battery.put(std.testing.allocator, "timeTo", .{ .integer = 3600 });
    try battery.put(std.testing.allocator, "rateW", .{ .float = 7.5 });
    try battery.put(std.testing.allocator, "onBattery", .{ .bool = true });
    try validateEventPayload(std.testing.allocator, "power.battery", .{ .object = battery });

    var profile_item: std.json.ObjectMap = .empty;
    defer profile_item.deinit(std.testing.allocator);
    try profile_item.put(std.testing.allocator, "profile", .{ .string = "balanced" });
    try profile_item.put(std.testing.allocator, "driver", .{ .string = "platform_profile" });

    var profiles: std.json.Array = .init(std.testing.allocator);
    defer profiles.deinit();
    try profiles.append(.{ .object = profile_item });

    var profile: std.json.ObjectMap = .empty;
    defer profile.deinit(std.testing.allocator);
    try profile.put(std.testing.allocator, "active", .{ .string = "balanced" });
    try profile.put(std.testing.allocator, "profiles", .{ .array = profiles });
    try validateEventPayload(std.testing.allocator, "power.profile", .{ .object = profile });

    var args: std.json.ObjectMap = .empty;
    defer args.deinit(std.testing.allocator);
    try args.put(std.testing.allocator, "profile", .{ .string = "power-saver" });
    try validateCommandPayload(std.testing.allocator, "power.profile.set", .{ .object = args });
}

test "schema validates command args and replies" {
    var args: std.json.ObjectMap = .empty;
    defer args.deinit(std.testing.allocator);
    try args.put(std.testing.allocator, "target", .{ .string = "term" });

    try validateCommandPayload(std.testing.allocator, "hyprland.focus", .{ .object = args });

    var reply: std.json.ObjectMap = .empty;
    defer reply.deinit(std.testing.allocator);
    try reply.put(std.testing.allocator, "focused", .{ .bool = true });

    try validateReplyPayload(std.testing.allocator, "hyprland.focus", .{ .object = reply });
}

test "schema validates hyprland.dispatch args and reply" {
    var args: std.json.ObjectMap = .empty;
    defer args.deinit(std.testing.allocator);
    try args.put(std.testing.allocator, "dispatcher", .{ .string = "workspace" });
    try args.put(std.testing.allocator, "args", .{ .string = "2" });

    try validateCommandPayload(std.testing.allocator, "hyprland.dispatch", .{ .object = args });

    var reply: std.json.ObjectMap = .empty;
    defer reply.deinit(std.testing.allocator);
    try reply.put(std.testing.allocator, "ok", .{ .bool = true });

    try validateReplyPayload(std.testing.allocator, "hyprland.dispatch", .{ .object = reply });

    // Missing field -> InvalidPayload
    var bad: std.json.ObjectMap = .empty;
    defer bad.deinit(std.testing.allocator);
    try bad.put(std.testing.allocator, "dispatcher", .{ .string = "workspace" });
    try std.testing.expectError(
        error.InvalidPayload,
        validateCommandPayload(std.testing.allocator, "hyprland.dispatch", .{ .object = bad }),
    );
}
