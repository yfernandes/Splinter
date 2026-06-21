const std = @import("std");

// Structs matching Hyprland j/ JSON responses.
// Parse with .ignore_unknown_fields = true — Hyprland returns many more fields.

pub const WorkspaceRef = struct {
    id: i64,
    name: []const u8,
};

/// From j/monitors
pub const Monitor = struct {
    id: i64,
    name: []const u8,
    activeWorkspace: WorkspaceRef,
    focused: bool,
};

/// From j/workspaces
pub const Workspace = struct {
    id: i64,
    name: []const u8,
    monitor: []const u8,
    windows: u32 = 0,
};

/// From j/clients
pub const Client = struct {
    address: []const u8,
    class: []const u8,
    title: []const u8,
    workspace: WorkspaceRef,
    monitor: i64,
    mapped: bool = true,
    floating: bool = false,
    pid: i64 = 0,
};

/// Owns the three j/ parse results. Call deinit() when done.
pub const ParsedInitialState = struct {
    monitors: std.json.Parsed([]Monitor),
    workspaces: std.json.Parsed([]Workspace),
    clients: std.json.Parsed([]Client),

    pub fn deinit(self: *ParsedInitialState) void {
        self.monitors.deinit();
        self.workspaces.deinit();
        self.clients.deinit();
    }
};

/// Typed socket2 event. All string slices are borrowed from the caller's
/// line buffer and are only valid for the duration of the EventHandler call.
/// Copy anything you need to keep.
pub const Event = union(enum) {
    workspace: struct { name: []const u8 },
    focused_mon: struct { monitor: []const u8, workspace: []const u8 },
    active_window: struct { class: []const u8, title: []const u8 },
    open_window: struct { address: []const u8, workspace: []const u8, class: []const u8, title: []const u8 },
    close_window: struct { address: []const u8 },
    create_workspace: struct { name: []const u8 },
    destroy_workspace: struct { name: []const u8 },
    monitor_added: struct { name: []const u8 },
    monitor_removed: struct { name: []const u8 },
    unknown,
};
