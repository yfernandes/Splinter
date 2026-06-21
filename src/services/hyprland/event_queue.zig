const std = @import("std");
const types = @import("types.zig");

pub const QueuedEvent = union(enum) {
    workspace: struct { name: []const u8 },
    focused_mon: struct { monitor: []const u8, workspace: []const u8 },
    active_window: struct { class: []const u8, title: []const u8 },
    open_window: struct { address: []const u8, workspace: []const u8, class: []const u8, title: []const u8 },
    close_window: struct { address: []const u8 },
    create_workspace: struct { name: []const u8 },
    destroy_workspace: struct { name: []const u8 },
    monitor_added: struct { name: []const u8 },
    monitor_removed: struct { name: []const u8 },
};

pub fn dupe(allocator: std.mem.Allocator, ev: types.Event) !?QueuedEvent {
    return switch (ev) {
        .workspace => |e| .{ .workspace = .{ .name = try allocator.dupe(u8, e.name) } },
        .focused_mon => |e| .{ .focused_mon = .{
            .monitor = try allocator.dupe(u8, e.monitor),
            .workspace = try allocator.dupe(u8, e.workspace),
        } },
        .active_window => |e| .{ .active_window = .{
            .class = try allocator.dupe(u8, e.class),
            .title = try allocator.dupe(u8, e.title),
        } },
        .open_window => |e| .{ .open_window = .{
            .address = try allocator.dupe(u8, e.address),
            .workspace = try allocator.dupe(u8, e.workspace),
            .class = try allocator.dupe(u8, e.class),
            .title = try allocator.dupe(u8, e.title),
        } },
        .close_window => |e| .{ .close_window = .{ .address = try allocator.dupe(u8, e.address) } },
        .create_workspace => |e| .{ .create_workspace = .{ .name = try allocator.dupe(u8, e.name) } },
        .destroy_workspace => |e| .{ .destroy_workspace = .{ .name = try allocator.dupe(u8, e.name) } },
        .monitor_added => |e| .{ .monitor_added = .{ .name = try allocator.dupe(u8, e.name) } },
        .monitor_removed => |e| .{ .monitor_removed = .{ .name = try allocator.dupe(u8, e.name) } },
        .unknown => null,
    };
}

pub fn free(allocator: std.mem.Allocator, ev: QueuedEvent) void {
    switch (ev) {
        .workspace => |e| allocator.free(e.name),
        .focused_mon => |e| {
            allocator.free(e.monitor);
            allocator.free(e.workspace);
        },
        .active_window => |e| {
            allocator.free(e.class);
            allocator.free(e.title);
        },
        .open_window => |e| {
            allocator.free(e.address);
            allocator.free(e.workspace);
            allocator.free(e.class);
            allocator.free(e.title);
        },
        .close_window => |e| allocator.free(e.address),
        .create_workspace => |e| allocator.free(e.name),
        .destroy_workspace => |e| allocator.free(e.name),
        .monitor_added => |e| allocator.free(e.name),
        .monitor_removed => |e| allocator.free(e.name),
    }
}
