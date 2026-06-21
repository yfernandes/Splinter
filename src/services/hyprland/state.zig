const std = @import("std");
const types = @import("types.zig");

pub const WorkspaceRecord = struct {
    id: i64,
    name: []const u8,
    monitor: []const u8,
    windows: u32,
    active: bool,
};

pub const ClientRecord = struct {
    address: []const u8,
    class: []const u8,
    title: []const u8,
    workspace_name: []const u8,
};

pub const MonitorRecord = struct {
    id: i64,
    name: []const u8,
    active_workspace_id: i64,
    active_workspace_name: []const u8,
    focused: bool,
};

pub const State = struct {
    allocator: std.mem.Allocator,
    workspaces: std.ArrayList(WorkspaceRecord),
    clients: std.ArrayList(ClientRecord),
    monitors: std.ArrayList(MonitorRecord),
    active_workspace_name: []const u8,
    active_window_class: []const u8,
    active_window_title: []const u8,
    focused_monitor_name: []const u8,

    pub fn init(allocator: std.mem.Allocator) !State {
        const active_workspace_name = try allocator.dupe(u8, "");
        errdefer allocator.free(active_workspace_name);
        const active_window_class = try allocator.dupe(u8, "");
        errdefer allocator.free(active_window_class);
        const active_window_title = try allocator.dupe(u8, "");
        errdefer allocator.free(active_window_title);
        const focused_monitor_name = try allocator.dupe(u8, "");
        errdefer allocator.free(focused_monitor_name);

        return .{
            .allocator = allocator,
            .workspaces = .empty,
            .clients = .empty,
            .monitors = .empty,
            .active_workspace_name = active_workspace_name,
            .active_window_class = active_window_class,
            .active_window_title = active_window_title,
            .focused_monitor_name = focused_monitor_name,
        };
    }

    pub fn deinit(self: *State) void {
        const a = self.allocator;

        for (self.workspaces.items) |ws| {
            a.free(ws.name);
            a.free(ws.monitor);
        }
        self.workspaces.deinit(a);

        for (self.clients.items) |cl| {
            a.free(cl.address);
            a.free(cl.class);
            a.free(cl.title);
            a.free(cl.workspace_name);
        }
        self.clients.deinit(a);

        for (self.monitors.items) |m| {
            a.free(m.name);
            a.free(m.active_workspace_name);
        }
        self.monitors.deinit(a);

        a.free(self.active_workspace_name);
        a.free(self.active_window_class);
        a.free(self.active_window_title);
        a.free(self.focused_monitor_name);
    }

    pub fn ingestMonitors(self: *State, monitors: []const types.Monitor) !void {
        for (monitors) |m| {
            const name = try self.allocator.dupe(u8, m.name);
            errdefer self.allocator.free(name);
            const ws_name = try self.allocator.dupe(u8, m.activeWorkspace.name);
            errdefer self.allocator.free(ws_name);

            try self.monitors.append(self.allocator, .{
                .id = m.id,
                .name = name,
                .active_workspace_id = m.activeWorkspace.id,
                .active_workspace_name = ws_name,
                .focused = m.focused,
            });

            if (m.focused) {
                self.allocator.free(self.focused_monitor_name);
                self.focused_monitor_name = try self.allocator.dupe(u8, m.name);
                self.allocator.free(self.active_workspace_name);
                self.active_workspace_name = try self.allocator.dupe(u8, m.activeWorkspace.name);
            }
        }
    }

    pub fn ingestWorkspaces(self: *State, workspaces: []const types.Workspace) !void {
        for (workspaces) |ws| {
            const name = try self.allocator.dupe(u8, ws.name);
            errdefer self.allocator.free(name);
            const monitor = try self.allocator.dupe(u8, ws.monitor);
            errdefer self.allocator.free(monitor);

            try self.workspaces.append(self.allocator, .{
                .id = ws.id,
                .name = name,
                .monitor = monitor,
                .windows = ws.windows,
                .active = std.mem.eql(u8, ws.name, self.active_workspace_name),
            });
        }
    }

    pub fn ingestClients(self: *State, clients: []const types.Client) !void {
        for (clients) |cl| {
            if (!cl.mapped) continue;

            const addr = try self.allocator.dupe(u8, cl.address);
            errdefer self.allocator.free(addr);
            const cls = try self.allocator.dupe(u8, cl.class);
            errdefer self.allocator.free(cls);
            const ttl = try self.allocator.dupe(u8, cl.title);
            errdefer self.allocator.free(ttl);
            const wsn = try self.allocator.dupe(u8, cl.workspace.name);
            errdefer self.allocator.free(wsn);

            try self.clients.append(self.allocator, .{
                .address = addr,
                .class = cls,
                .title = ttl,
                .workspace_name = wsn,
            });
        }
    }

    pub fn applyWorkspaceSwitch(self: *State, name: []const u8) void {
        for (self.workspaces.items) |*ws| {
            ws.active = std.mem.eql(u8, ws.name, name);
        }
        self.setActiveWorkspaceName(name);

        for (self.monitors.items) |*m| {
            if (std.mem.eql(u8, m.name, self.focused_monitor_name)) {
                const ws_name = self.allocator.dupe(u8, name) catch return;
                self.allocator.free(m.active_workspace_name);
                m.active_workspace_name = ws_name;
                m.active_workspace_id = self.findWorkspaceId(name);
                break;
            }
        }
    }

    pub fn applyFocusedMon(self: *State, monitor: []const u8, workspace: []const u8) void {
        self.setFocusedMonitorName(monitor);
        self.setActiveWorkspaceName(workspace);

        for (self.workspaces.items) |*ws| {
            ws.active = std.mem.eql(u8, ws.name, workspace);
        }
        for (self.monitors.items) |*m| {
            m.focused = std.mem.eql(u8, m.name, monitor);
            if (m.focused) {
                const ws_name = self.allocator.dupe(u8, workspace) catch continue;
                self.allocator.free(m.active_workspace_name);
                m.active_workspace_name = ws_name;
                m.active_workspace_id = self.findWorkspaceId(workspace);
            }
        }
    }

    pub fn applyActiveWindow(self: *State, class: []const u8, title: []const u8) void {
        const c = self.allocator.dupe(u8, class) catch return;
        const t = self.allocator.dupe(u8, title) catch {
            self.allocator.free(c);
            return;
        };
        self.allocator.free(self.active_window_class);
        self.allocator.free(self.active_window_title);
        self.active_window_class = c;
        self.active_window_title = t;
    }

    pub fn applyOpenWindow(self: *State, address: []const u8, workspace: []const u8, class: []const u8, title: []const u8) void {
        for (self.clients.items) |cl| {
            if (std.mem.eql(u8, cl.address, address)) return;
        }

        const addr = self.allocator.dupe(u8, address) catch return;
        const cls = self.allocator.dupe(u8, class) catch {
            self.allocator.free(addr);
            return;
        };
        const ttl = self.allocator.dupe(u8, title) catch {
            self.allocator.free(addr);
            self.allocator.free(cls);
            return;
        };
        const wsn = self.allocator.dupe(u8, workspace) catch {
            self.allocator.free(addr);
            self.allocator.free(cls);
            self.allocator.free(ttl);
            return;
        };

        self.clients.append(self.allocator, .{
            .address = addr,
            .class = cls,
            .title = ttl,
            .workspace_name = wsn,
        }) catch {
            self.allocator.free(addr);
            self.allocator.free(cls);
            self.allocator.free(ttl);
            self.allocator.free(wsn);
            return;
        };

        for (self.workspaces.items) |*ws| {
            if (std.mem.eql(u8, ws.name, workspace)) {
                ws.windows += 1;
                break;
            }
        }
    }

    pub fn applyCloseWindow(self: *State, address: []const u8) void {
        for (self.clients.items, 0..) |cl, i| {
            if (!std.mem.eql(u8, cl.address, address)) continue;

            for (self.workspaces.items) |*ws| {
                if (std.mem.eql(u8, ws.name, cl.workspace_name)) {
                    if (ws.windows > 0) ws.windows -= 1;
                    break;
                }
            }
            self.allocator.free(cl.address);
            self.allocator.free(cl.class);
            self.allocator.free(cl.title);
            self.allocator.free(cl.workspace_name);
            _ = self.clients.swapRemove(i);
            return;
        }
    }

    pub fn applyCreateWorkspace(self: *State, name: []const u8) void {
        for (self.workspaces.items) |ws| {
            if (std.mem.eql(u8, ws.name, name)) return;
        }
        const n = self.allocator.dupe(u8, name) catch return;
        const m = self.allocator.dupe(u8, "") catch {
            self.allocator.free(n);
            return;
        };
        self.workspaces.append(self.allocator, .{
            .id = 0,
            .name = n,
            .monitor = m,
            .windows = 0,
            .active = false,
        }) catch {
            self.allocator.free(n);
            self.allocator.free(m);
        };
    }

    pub fn applyDestroyWorkspace(self: *State, name: []const u8) void {
        for (self.workspaces.items, 0..) |ws, i| {
            if (!std.mem.eql(u8, ws.name, name)) continue;
            self.allocator.free(ws.name);
            self.allocator.free(ws.monitor);
            _ = self.workspaces.swapRemove(i);
            return;
        }
    }

    pub fn applyMonitorAdded(self: *State, name: []const u8) void {
        for (self.monitors.items) |m| {
            if (std.mem.eql(u8, m.name, name)) return;
        }
        const n = self.allocator.dupe(u8, name) catch return;
        const ws = self.allocator.dupe(u8, "") catch {
            self.allocator.free(n);
            return;
        };
        self.monitors.append(self.allocator, .{
            .id = 0,
            .name = n,
            .active_workspace_id = 0,
            .active_workspace_name = ws,
            .focused = false,
        }) catch {
            self.allocator.free(n);
            self.allocator.free(ws);
        };
    }

    pub fn applyMonitorRemoved(self: *State, name: []const u8) void {
        for (self.monitors.items, 0..) |m, i| {
            if (!std.mem.eql(u8, m.name, name)) continue;
            self.allocator.free(m.name);
            self.allocator.free(m.active_workspace_name);
            _ = self.monitors.swapRemove(i);
            return;
        }
    }

    pub fn findWorkspaceId(self: *const State, name: []const u8) i64 {
        for (self.workspaces.items) |ws| {
            if (std.mem.eql(u8, ws.name, name)) return ws.id;
        }
        return 0;
    }

    fn setActiveWorkspaceName(self: *State, name: []const u8) void {
        const owned = self.allocator.dupe(u8, name) catch return;
        self.allocator.free(self.active_workspace_name);
        self.active_workspace_name = owned;
    }

    fn setFocusedMonitorName(self: *State, name: []const u8) void {
        const owned = self.allocator.dupe(u8, name) catch return;
        self.allocator.free(self.focused_monitor_name);
        self.focused_monitor_name = owned;
    }
};
