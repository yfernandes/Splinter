const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const state_mod = @import("state.zig");

const log = std.log.scoped(.hyprland);

pub fn all(allocator: std.mem.Allocator, broker: *broker_mod.Broker, state: *const state_mod.State) void {
    workspaces(allocator, broker, state);
    activeWorkspace(allocator, broker, state);
    clients(allocator, broker, state);
    monitors(allocator, broker, state);
    activeWindow(allocator, broker, state);
}

pub fn workspaces(allocator: std.mem.Allocator, broker: *broker_mod.Broker, state: *const state_mod.State) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr: std.json.Array = .init(a);
    for (state.workspaces.items) |ws| {
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "id", .{ .integer = ws.id }) catch continue;
        obj.put(a, "name", .{ .string = ws.name }) catch continue;
        obj.put(a, "monitor", .{ .string = ws.monitor }) catch continue;
        obj.put(a, "windows", .{ .integer = @as(i64, ws.windows) }) catch continue;
        obj.put(a, "active", .{ .bool = ws.active }) catch continue;
        arr.append(.{ .object = obj }) catch continue;
    }
    var root: std.json.ObjectMap = .empty;
    root.put(a, "workspaces", .{ .array = arr }) catch return;
    broker.publish("hyprland.workspaces", .{ .object = root }) catch |err|
        log.warn("publish hyprland.workspaces: {s}", .{@errorName(err)});
}

pub fn activeWorkspace(allocator: std.mem.Allocator, broker: *broker_mod.Broker, state: *const state_mod.State) void {
    var id: i64 = 0;
    var monitor: []const u8 = "";
    for (state.workspaces.items) |ws| {
        if (ws.active) {
            id = ws.id;
            monitor = ws.monitor;
            break;
        }
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "id", .{ .integer = id }) catch return;
    obj.put(a, "name", .{ .string = state.active_workspace_name }) catch return;
    obj.put(a, "monitor", .{ .string = monitor }) catch return;
    broker.publish("hyprland.activeworkspace", .{ .object = obj }) catch |err|
        log.warn("publish hyprland.activeworkspace: {s}", .{@errorName(err)});
}

pub fn clients(allocator: std.mem.Allocator, broker: *broker_mod.Broker, state: *const state_mod.State) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr: std.json.Array = .init(a);
    for (state.clients.items) |cl| {
        const ws_id = state.findWorkspaceId(cl.workspace_name);
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "address", .{ .string = cl.address }) catch continue;
        obj.put(a, "class", .{ .string = cl.class }) catch continue;
        obj.put(a, "title", .{ .string = cl.title }) catch continue;
        obj.put(a, "workspaceId", .{ .integer = ws_id }) catch continue;
        obj.put(a, "workspaceName", .{ .string = cl.workspace_name }) catch continue;
        arr.append(.{ .object = obj }) catch continue;
    }
    var root: std.json.ObjectMap = .empty;
    root.put(a, "clients", .{ .array = arr }) catch return;
    broker.publish("hyprland.clients", .{ .object = root }) catch |err|
        log.warn("publish hyprland.clients: {s}", .{@errorName(err)});
}

pub fn monitors(allocator: std.mem.Allocator, broker: *broker_mod.Broker, state: *const state_mod.State) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr: std.json.Array = .init(a);
    for (state.monitors.items) |m| {
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "id", .{ .integer = m.id }) catch continue;
        obj.put(a, "name", .{ .string = m.name }) catch continue;
        obj.put(a, "activeWorkspaceId", .{ .integer = m.active_workspace_id }) catch continue;
        obj.put(a, "activeWorkspaceName", .{ .string = m.active_workspace_name }) catch continue;
        obj.put(a, "focused", .{ .bool = m.focused }) catch continue;
        arr.append(.{ .object = obj }) catch continue;
    }
    var root: std.json.ObjectMap = .empty;
    root.put(a, "monitors", .{ .array = arr }) catch return;
    broker.publish("hyprland.monitors", .{ .object = root }) catch |err|
        log.warn("publish hyprland.monitors: {s}", .{@errorName(err)});
}

pub fn activeWindow(allocator: std.mem.Allocator, broker: *broker_mod.Broker, state: *const state_mod.State) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "class", .{ .string = state.active_window_class }) catch return;
    obj.put(a, "title", .{ .string = state.active_window_title }) catch return;
    broker.publish("hyprland.activewindow", .{ .object = obj }) catch |err|
        log.warn("publish hyprland.activewindow: {s}", .{@errorName(err)});
}
