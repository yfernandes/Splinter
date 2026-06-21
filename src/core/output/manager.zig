const std = @import("std");
const seam = @cImport({
    @cInclude("shell.h");
});
const config = @import("../config/config.zig");
const ipc = @import("../ipc/broker.zig");
const logger = @import("../log/log.zig");

const log = logger.scoped(.output);

const MonitorRecord = struct {
    id: i32,
    connector: []const u8,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    scale: f64,
};

const SurfaceHandle = struct {
    monitor_id: i32,
    name: []const u8,
    handle: *anyopaque,
};

pub const OutputManager = struct {
    allocator: std.mem.Allocator,
    surfaces_cfg: []const config.SurfaceConfig,
    ui_path: []const u8,
    broker: *ipc.Broker,
    monitors: std.ArrayList(MonitorRecord),
    surfaces: std.ArrayList(SurfaceHandle),

    pub fn init(
        allocator: std.mem.Allocator,
        cfg: config.Config,
        broker: *ipc.Broker,
    ) OutputManager {
        return .{
            .allocator = allocator,
            .surfaces_cfg = cfg.surfaces,
            .ui_path = cfg.ui_path,
            .broker = broker,
            .monitors = std.ArrayList(MonitorRecord).empty,
            .surfaces = std.ArrayList(SurfaceHandle).empty,
        };
    }

    pub fn deinit(self: *OutputManager) void {
        for (self.monitors.items) |m| self.allocator.free(m.connector);
        self.monitors.deinit(self.allocator);
        for (self.surfaces.items) |s| {
            seam.shell_destroy_surface(s.handle);
            self.allocator.free(s.name);
        }
        self.surfaces.deinit(self.allocator);
    }

    pub fn onMonitorAdded(
        self: *OutputManager,
        id: i32,
        connector: []const u8,
        x: i32,
        y: i32,
        w: i32,
        h: i32,
        scale: f64,
    ) void {
        const conn_owned = self.allocator.dupe(u8, connector) catch |err| {
            log.err("OOM duplicating connector: {s}", .{@errorName(err)});
            return;
        };
        errdefer self.allocator.free(conn_owned);

        self.monitors.append(self.allocator, .{
            .id = id,
            .connector = conn_owned,
            .x = x,
            .y = y,
            .width = w,
            .height = h,
            .scale = scale,
        }) catch |err| {
            self.allocator.free(conn_owned);
            log.err("OOM tracking monitor: {s}", .{@errorName(err)});
            return;
        };

        log.info("monitor added: id={d} connector={s} {d}x{d}", .{ id, conn_owned, w, h });
        self.createSurfacesForMonitor(id, conn_owned);
        self.publishMonitors();
    }

    pub fn onMonitorRemoved(self: *OutputManager, id: i32) void {
        // Destroy and remove all surfaces on this monitor.
        var i: usize = 0;
        while (i < self.surfaces.items.len) {
            const s = self.surfaces.items[i];
            if (s.monitor_id == id) {
                seam.shell_destroy_surface(s.handle);
                self.allocator.free(s.name);
                _ = self.surfaces.swapRemove(i);
            } else {
                i += 1;
            }
        }

        // Remove from monitor list.
        for (self.monitors.items, 0..) |m, idx| {
            if (m.id == id) {
                log.info("monitor removed: id={d} connector={s}", .{ id, m.connector });
                self.allocator.free(m.connector);
                _ = self.monitors.swapRemove(idx);
                break;
            }
        }

        self.publishMonitors();
    }

    fn createSurfacesForMonitor(self: *OutputManager, monitor_id: i32, connector: []const u8) void {
        for (self.surfaces_cfg) |sc| {
            if (!targetsMonitor(sc, connector)) continue;

            // Build: app://local/<entry>?monitor=<connector>&role=<name>
            const entry_uri = std.fmt.allocPrint(
                self.allocator,
                "app://local/{s}?monitor={s}&role={s}",
                .{ sc.entry, connector, sc.name },
            ) catch |err| {
                log.err("OOM building URI for surface '{s}': {s}", .{ sc.name, @errorName(err) });
                continue;
            };
            defer self.allocator.free(entry_uri);

            const entry_uri_z = self.allocator.dupeZ(u8, entry_uri) catch |err| {
                log.err("OOM for null-terminated URI: {s}", .{@errorName(err)});
                continue;
            };
            defer self.allocator.free(entry_uri_z);

            const ns_z = self.allocator.dupeZ(u8, sc.name) catch |err| {
                log.err("OOM for namespace: {s}", .{@errorName(err)});
                continue;
            };
            defer self.allocator.free(ns_z);

            const spec = seam.ShellSurfaceSpec{
                .namespace_name = ns_z.ptr,
                .entry_uri = entry_uri_z.ptr,
                .monitor_id = monitor_id,
                .width = @intCast(sc.width),
                .height = @intCast(sc.height),
                .layer = @intFromEnum(sc.layer),
                .anchor_left = if (sc.anchor_left) 1 else 0,
                .anchor_right = if (sc.anchor_right) 1 else 0,
                .anchor_top = if (sc.anchor_top) 1 else 0,
                .anchor_bottom = if (sc.anchor_bottom) 1 else 0,
                .exclusive_zone = sc.exclusive_zone,
                .keyboard_mode = @intFromEnum(sc.keyboard_mode),
            };

            const handle = seam.shell_create_surface(&spec);
            if (handle == null) {
                log.err("failed to create surface '{s}' on monitor {d}", .{ sc.name, monitor_id });
                continue;
            }

            const name_owned = self.allocator.dupe(u8, sc.name) catch |err| {
                seam.shell_destroy_surface(handle);
                log.err("OOM for surface name: {s}", .{@errorName(err)});
                continue;
            };

            self.surfaces.append(self.allocator, .{
                .monitor_id = monitor_id,
                .name = name_owned,
                .handle = handle.?,
            }) catch |err| {
                seam.shell_destroy_surface(handle);
                self.allocator.free(name_owned);
                log.err("OOM tracking surface: {s}", .{@errorName(err)});
                continue;
            };

            log.info("surface created: '{s}' on {s} ({s})", .{ sc.name, connector, entry_uri });
        }
    }

    fn publishMonitors(self: *OutputManager) void {
        // Build a temporary JSON Value tree for the payload; use a scratch arena so
        // everything is freed in one shot after broker.publish() returns.
        var tmp = std.heap.ArenaAllocator.init(self.allocator);
        defer tmp.deinit();
        const arena = tmp.allocator();

        const payload = buildMonitorPayload(arena, self.monitors.items) catch |err| {
            log.warn("failed to build shell.monitors payload: {s}", .{@errorName(err)});
            return;
        };

        self.broker.publish("shell.monitors", payload) catch |err| {
            log.warn("failed to publish shell.monitors: {s}", .{@errorName(err)});
        };
    }
};

fn targetsMonitor(sc: config.SurfaceConfig, connector: []const u8) bool {
    const filter = sc.monitors orelse return true; // null = all monitors
    if (filter.len == 0) return true;
    for (filter) |m| {
        if (std.mem.eql(u8, m, connector)) return true;
    }
    return false;
}

fn buildMonitorPayload(arena: std.mem.Allocator, monitors: []const MonitorRecord) !std.json.Value {
    var arr = std.json.Array.init(arena);

    for (monitors) |m| {
        var obj = std.json.ObjectMap.empty;
        try obj.put(arena, "id", .{ .integer = m.id });
        try obj.put(arena, "connector", .{ .string = try arena.dupe(u8, m.connector) });
        try obj.put(arena, "x", .{ .integer = m.x });
        try obj.put(arena, "y", .{ .integer = m.y });
        try obj.put(arena, "width", .{ .integer = m.width });
        try obj.put(arena, "height", .{ .integer = m.height });
        try obj.put(arena, "scale", .{ .float = m.scale });
        try arr.append(.{ .object = obj });
    }

    var root = std.json.ObjectMap.empty;
    try root.put(arena, "monitors", .{ .array = arr });
    return .{ .object = root };
}
