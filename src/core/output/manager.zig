const std = @import("std");
const seam = @cImport({
    @cInclude("shell.h");
});
const config = @import("../config/config.zig");
const ipc = @import("../ipc/broker.zig");
const schema = @import("../ipc/schema.zig");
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

const StrutHandle = struct {
    monitor_id: i32,
    edge: u8, // 0=left 1=right 2=top 3=bottom
    handle: *anyopaque,
};

pub const OutputManager = struct {
    allocator: std.mem.Allocator,
    surfaces_cfg: []const config.SurfaceConfig,
    ui_path: []const u8,
    broker: *ipc.Broker,
    monitors: std.ArrayList(MonitorRecord),
    surfaces: std.ArrayList(SurfaceHandle),
    struts: std.ArrayList(StrutHandle),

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
            .struts = std.ArrayList(StrutHandle).empty,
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
        for (self.struts.items) |s| seam.shell_destroy_strut(s.handle);
        self.struts.deinit(self.allocator);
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
        self.createSurfacesForMonitor(id, conn_owned, w, h);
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

    fn createSurfacesForMonitor(
        self: *OutputManager,
        monitor_id: i32,
        connector: []const u8,
        monitor_width: i32,
        monitor_height: i32,
    ) void {
        for (self.surfaces_cfg) |sc| {
            if (!targetsMonitor(sc, connector)) continue;
            if (sc.singleton and self.findSurfaceByName(sc.name) != null) continue;

            // Build: app://local/<entry>?monitor=<connector>&role=<name>
            const surface_monitor_id: i32 = if (sc.singleton) -1 else monitor_id;
            const surface_connector = if (sc.singleton) "global" else connector;
            const entry_uri = std.fmt.allocPrint(
                self.allocator,
                "app://local/{s}?monitor={s}&role={s}",
                .{ sc.entry, surface_connector, sc.name },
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

            const input_region_width: i32 = if (sc.input_region_width > 0)
                @intCast(sc.input_region_width)
            else if (sc.input_region_height > 0)
                monitor_width
            else
                0;
            const input_region_height: i32 = if (sc.input_region_height > 0)
                @intCast(sc.input_region_height)
            else if (sc.input_region_width > 0)
                monitor_height
            else
                0;

            const spec = seam.ShellSurfaceSpec{
                .namespace_name = ns_z.ptr,
                .entry_uri = entry_uri_z.ptr,
                .monitor_id = surface_monitor_id,
                .width = @intCast(sc.width),
                .height = @intCast(sc.height),
                .layer = @intFromEnum(sc.layer),
                .anchor_left = if (sc.anchor_left) 1 else 0,
                .anchor_right = if (sc.anchor_right) 1 else 0,
                .anchor_top = if (sc.anchor_top) 1 else 0,
                .anchor_bottom = if (sc.anchor_bottom) 1 else 0,
                .exclusive_zone = sc.exclusive_zone,
                .keyboard_mode = @intFromEnum(sc.keyboard_mode),
                .passthrough_input = if (sc.passthrough_input) 1 else 0,
                .transparent_surface = if (sc.transparent_surface) 1 else 0,
                .low_memory_webkit = if (sc.low_memory_webkit) 1 else 0,
                .input_region_x = @intCast(sc.input_region_x),
                .input_region_y = @intCast(sc.input_region_y),
                .input_region_width = input_region_width,
                .input_region_height = input_region_height,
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
                .monitor_id = surface_monitor_id,
                .name = name_owned,
                .handle = handle.?,
            }) catch |err| {
                seam.shell_destroy_surface(handle);
                self.allocator.free(name_owned);
                log.err("OOM tracking surface: {s}", .{@errorName(err)});
                continue;
            };

            log.info("surface created: '{s}' on {s} ({s})", .{ sc.name, surface_connector, entry_uri });
        }
    }

    pub fn registerCommands(self: *OutputManager, broker: *ipc.Broker) void {
        broker.registerCommand("shell.surface.setExclusiveZone", .{
            .context = self,
            .call = handleSetExclusiveZone,
        }) catch |err| {
            log.err("failed to register shell.surface.setExclusiveZone: {s}", .{@errorName(err)});
        };
        broker.registerCommand("shell.surface.claimEdge", .{
            .context = self,
            .call = handleClaimEdge,
        }) catch |err| {
            log.err("failed to register shell.surface.claimEdge: {s}", .{@errorName(err)});
        };
    }

    fn findSurfaceByName(self: *OutputManager, name: []const u8) ?*anyopaque {
        for (self.surfaces.items) |s| {
            if (std.mem.eql(u8, s.name, name)) return s.handle;
        }
        return null;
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

fn handleSetExclusiveZone(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const self: *OutputManager = @ptrCast(@alignCast(context));
    const args = try std.json.parseFromValue(schema.ShellSurfaceSetExclusiveZoneArgs, allocator, payload, .{ .ignore_unknown_fields = true });
    defer args.deinit();

    const handle = self.findSurfaceByName(args.value.name);
    if (handle) |h| {
        seam.shell_set_exclusive_zone(h, @intCast(args.value.zone));
    } else {
        log.warn("set_exclusive_zone: surface '{s}' not found", .{args.value.name});
    }

    var obj: std.json.ObjectMap = .empty;
    try obj.put(allocator, try allocator.dupe(u8, "ok"), .{ .bool = handle != null });
    return .{ .object = obj };
}

fn handleClaimEdge(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const self: *OutputManager = @ptrCast(@alignCast(context));
    const args = try std.json.parseFromValue(schema.ShellSurfaceClaimEdgeArgs, allocator, payload, .{ .ignore_unknown_fields = true });
    defer args.deinit();

    const edge: u8 = if (std.mem.eql(u8, args.value.edge, "left")) 0
        else if (std.mem.eql(u8, args.value.edge, "right")) 1
        else if (std.mem.eql(u8, args.value.edge, "top")) 2
        else if (std.mem.eql(u8, args.value.edge, "bottom")) 3
        else return error.InvalidEdge;

    // Destroy existing struts for this edge across all monitors.
    var i: usize = 0;
    while (i < self.struts.items.len) {
        if (self.struts.items[i].edge == edge) {
            seam.shell_destroy_strut(self.struts.items[i].handle);
            _ = self.struts.swapRemove(i);
        } else {
            i += 1;
        }
    }

    // Create a new strut on every known monitor if pixels > 0.
    if (args.value.pixels > 0) {
        for (self.monitors.items) |m| {
            const handle = seam.shell_create_strut(@intCast(edge), @intCast(args.value.pixels), m.id);
            if (handle) |h| {
                self.struts.append(self.allocator, .{
                    .monitor_id = m.id,
                    .edge = edge,
                    .handle = h,
                }) catch |err| {
                    seam.shell_destroy_strut(h);
                    log.err("OOM tracking strut: {s}", .{@errorName(err)});
                };
            } else {
                log.err("failed to create strut for edge={d} pixels={d} on monitor {d}", .{ edge, args.value.pixels, m.id });
            }
        }
        log.info("edge claim: {s} = {d}px ({d} struts)", .{ args.value.edge, args.value.pixels, self.struts.items.len });
    } else {
        log.info("edge claim: {s} released", .{args.value.edge});
    }

    var obj = std.json.ObjectMap.empty;
    try obj.put(allocator, try allocator.dupe(u8, "ok"), .{ .bool = true });
    return .{ .object = obj };
}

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
