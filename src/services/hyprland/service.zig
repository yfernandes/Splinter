// Hyprland service module — the first concrete instance of the service-module pattern.
//
// Threading contract (M01-T02):
//   The socket reader thread calls onEvent() which copies event data and pushes
//   it onto a mutex-protected queue, then schedules drain() on the GLib main loop
//   via shell_schedule_idle().  All state mutation and broker.publish() calls
//   happen inside drain(), on the main loop thread, so no locks are needed around
//   the in-core state or the broker.

const std = @import("std");
const seam = @cImport({
    @cInclude("shell.h");
});
const socket_mod = @import("socket.zig");
const types = @import("types.zig");
const broker_mod = @import("../../core/ipc/broker.zig");

const log = std.log.scoped(.hyprland);

// ---- In-core state records (main-thread-only; no locks needed) ----

const WorkspaceRecord = struct {
    id: i64,
    name: []const u8,    // owned
    monitor: []const u8, // owned; Wayland connector matches shell.monitors[i].connector
    windows: u32,
    active: bool,
};

const ClientRecord = struct {
    address: []const u8,       // owned
    class: []const u8,         // owned
    title: []const u8,         // owned
    workspace_name: []const u8, // owned
};

const MonitorRecord = struct {
    id: i64,
    name: []const u8,                  // owned; Wayland connector
    active_workspace_id: i64,
    active_workspace_name: []const u8, // owned
    focused: bool,
};

// ---- Queued events (owned copies produced on the reader thread) ----

const QueuedEvent = union(enum) {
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

fn dupeEvent(allocator: std.mem.Allocator, ev: types.Event) !?QueuedEvent {
    return switch (ev) {
        .workspace => |e| .{ .workspace = .{ .name = try allocator.dupe(u8, e.name) } },
        .focused_mon => |e| .{ .focused_mon = .{
            .monitor   = try allocator.dupe(u8, e.monitor),
            .workspace = try allocator.dupe(u8, e.workspace),
        } },
        .active_window => |e| .{ .active_window = .{
            .class = try allocator.dupe(u8, e.class),
            .title = try allocator.dupe(u8, e.title),
        } },
        .open_window => |e| .{ .open_window = .{
            .address   = try allocator.dupe(u8, e.address),
            .workspace = try allocator.dupe(u8, e.workspace),
            .class     = try allocator.dupe(u8, e.class),
            .title     = try allocator.dupe(u8, e.title),
        } },
        .close_window => |e| .{ .close_window = .{ .address = try allocator.dupe(u8, e.address) } },
        .create_workspace => |e| .{ .create_workspace = .{ .name = try allocator.dupe(u8, e.name) } },
        .destroy_workspace => |e| .{ .destroy_workspace = .{ .name = try allocator.dupe(u8, e.name) } },
        .monitor_added => |e| .{ .monitor_added = .{ .name = try allocator.dupe(u8, e.name) } },
        .monitor_removed => |e| .{ .monitor_removed = .{ .name = try allocator.dupe(u8, e.name) } },
        .unknown => null,
    };
}

fn freeEvent(allocator: std.mem.Allocator, ev: QueuedEvent) void {
    switch (ev) {
        .workspace => |e| allocator.free(e.name),
        .focused_mon => |e| { allocator.free(e.monitor); allocator.free(e.workspace); },
        .active_window => |e| { allocator.free(e.class); allocator.free(e.title); },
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

// ---- Service context (heap-allocated for stable pointer) ----

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    socket_dir: []const u8, // owned; used by the dispatch command handler

    // In-core state — main thread only
    workspaces: std.ArrayList(WorkspaceRecord),
    clients: std.ArrayList(ClientRecord),
    monitors: std.ArrayList(MonitorRecord),
    active_workspace_name: []const u8, // owned; matches workspaces[i].name where .active
    active_window_class: []const u8,   // owned
    active_window_title: []const u8,   // owned
    focused_monitor_name: []const u8,  // owned; matches monitors[i].name where .focused

    // Cross-thread event queue (std.atomic.Mutex is Zig 0.16's spinlock)
    queue_mu: std.atomic.Mutex,
    pending: std.ArrayList(QueuedEvent),
};

fn deinitCtx(ctx: *ServiceCtx) void {
    const a = ctx.allocator;

    a.free(ctx.socket_dir);

    for (ctx.pending.items) |ev| freeEvent(a, ev);
    ctx.pending.deinit(a);

    for (ctx.workspaces.items) |ws| { a.free(ws.name); a.free(ws.monitor); }
    ctx.workspaces.deinit(a);

    for (ctx.clients.items) |cl| {
        a.free(cl.address);
        a.free(cl.class);
        a.free(cl.title);
        a.free(cl.workspace_name);
    }
    ctx.clients.deinit(a);

    for (ctx.monitors.items) |m| { a.free(m.name); a.free(m.active_workspace_name); }
    ctx.monitors.deinit(a);

    a.free(ctx.active_workspace_name);
    a.free(ctx.active_window_class);
    a.free(ctx.active_window_title);
    a.free(ctx.focused_monitor_name);
}

// ---- Public handle ----

pub const HyprlandService = struct {
    ctx: *ServiceCtx,
    reader: socket_mod.Reader,

    /// Start the Hyprland service: hydrate state from j/ queries and begin listening
    /// to the event socket.  Returns error.NotRunningUnderHyprland if the env var
    /// HYPRLAND_INSTANCE_SIGNATURE is absent.
    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !HyprlandService {
        const socket_dir = try socket_mod.resolveSocketDir(allocator);
        // ctx and Reader each dupe socket_dir; free the original after both capture it.
        defer allocator.free(socket_dir);

        var initial = try socket_mod.hydrate(allocator, socket_dir);
        defer initial.deinit();

        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        ctx.* = .{
            .allocator              = allocator,
            .broker                 = broker,
            .socket_dir             = try allocator.dupe(u8, socket_dir),
            .workspaces             = .empty,
            .clients                = .empty,
            .monitors               = .empty,
            .active_workspace_name  = try allocator.dupe(u8, ""),
            .active_window_class    = try allocator.dupe(u8, ""),
            .active_window_title    = try allocator.dupe(u8, ""),
            .focused_monitor_name   = try allocator.dupe(u8, ""),
            .queue_mu               = .unlocked,
            .pending                = .empty,
        };
        errdefer deinitCtx(ctx);

        try ingestMonitors(ctx, initial.monitors.value);
        try ingestWorkspaces(ctx, initial.workspaces.value);
        try ingestClients(ctx, initial.clients.value);

        publishAll(ctx);

        try broker.registerCommand("hyprland.dispatch", .{
            .context = ctx,
            .call    = handleDispatch,
        });

        const reader = try socket_mod.Reader.start(allocator, socket_dir, .{
            .context = ctx,
            .call    = onEvent,
        });

        return .{ .ctx = ctx, .reader = reader };
    }

    pub fn stop(self: *HyprlandService) void {
        self.reader.stop();
        const a = self.ctx.allocator;
        deinitCtx(self.ctx);
        a.destroy(self.ctx);
    }
};

// ---- Dispatch command handler (called from main loop via broker) ----
//
// Issues `dispatch <dispatcher> <args>` on the request socket and returns
// `{ ok: true }` on success.  The call is synchronous but completes within
// a few milliseconds on a Unix socket, which is acceptable for a personal
// shell.  The broker has already schema-validated the payload before calling
// this, so we can rely on the fields being present strings.

fn handleDispatch(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const fields = payload.object;
    const dispatcher = fields.get("dispatcher").?.string;
    const args       = fields.get("args").?.string;

    const cmd = try std.fmt.allocPrint(allocator, "dispatch {s} {s}", .{ dispatcher, args });
    defer allocator.free(cmd);

    const response = try socket_mod.request(allocator, ctx.socket_dir, cmd);
    defer allocator.free(response);

    const ok = std.mem.startsWith(u8, response, "ok");
    if (!ok) log.warn("hyprland dispatch '{s} {s}' replied: {s}", .{ dispatcher, args, response });

    var result: std.json.ObjectMap = .empty;
    errdefer result.deinit(allocator);
    const ok_key = try allocator.dupe(u8, "ok");
    errdefer allocator.free(ok_key);
    try result.put(allocator, ok_key, .{ .bool = ok });
    return .{ .object = result };
}

// ---- Event handler (called from reader thread) ----

fn onEvent(context: *anyopaque, event: types.Event) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    const queued = dupeEvent(ctx.allocator, event) catch |err| {
        log.warn("OOM copying hyprland event: {s}", .{@errorName(err)});
        return;
    };
    const qev = queued orelse return; // .unknown dropped silently

    while (!ctx.queue_mu.tryLock()) {}
    ctx.pending.append(ctx.allocator, qev) catch {
        ctx.queue_mu.unlock();
        freeEvent(ctx.allocator, qev);
        log.warn("OOM appending hyprland event to queue", .{});
        return;
    };
    ctx.queue_mu.unlock();

    // Wake the main loop. Multiple idle callbacks for the same ctx are fine —
    // each call to drain() atomically swaps the pending list and processes it.
    seam.shell_schedule_idle(drainCallback, @ptrCast(ctx));
}

fn drainCallback(ctx_ptr: ?*anyopaque) callconv(.c) void {
    drain(@ptrCast(@alignCast(ctx_ptr.?)));
}

// ---- Drain (always on main thread via g_idle_add) ----

fn drain(ctx: *ServiceCtx) void {
    while (!ctx.queue_mu.tryLock()) {}
    const events = ctx.pending.toOwnedSlice(ctx.allocator) catch {
        ctx.queue_mu.unlock();
        return;
    };
    ctx.queue_mu.unlock();
    defer {
        for (events) |ev| freeEvent(ctx.allocator, ev);
        ctx.allocator.free(events);
    }

    const Dirty = struct {
        workspaces: bool     = false,
        activeworkspace: bool = false,
        clients: bool        = false,
        monitors: bool       = false,
        activewindow: bool   = false,
    };
    var dirty: Dirty = .{};

    for (events) |ev| {
        switch (ev) {
            .workspace => |e| {
                applyWorkspaceSwitch(ctx, e.name);
                dirty.workspaces     = true;
                dirty.activeworkspace = true;
                dirty.monitors       = true; // focused monitor's activeWorkspace changed
            },
            .focused_mon => |e| {
                applyFocusedMon(ctx, e.monitor, e.workspace);
                dirty.monitors       = true;
                dirty.workspaces     = true; // active flags change
                dirty.activeworkspace = true;
            },
            .active_window => |e| {
                applyActiveWindow(ctx, e.class, e.title);
                dirty.activewindow = true;
            },
            .open_window => |e| {
                applyOpenWindow(ctx, e.address, e.workspace, e.class, e.title);
                dirty.clients    = true;
                dirty.workspaces = true; // windows count changed
            },
            .close_window => |e| {
                applyCloseWindow(ctx, e.address);
                dirty.clients    = true;
                dirty.workspaces = true;
            },
            .create_workspace => |e| {
                applyCreateWorkspace(ctx, e.name);
                dirty.workspaces = true;
            },
            .destroy_workspace => |e| {
                applyDestroyWorkspace(ctx, e.name);
                dirty.workspaces     = true;
                dirty.activeworkspace = dirty.activeworkspace or
                    std.mem.eql(u8, e.name, ctx.active_workspace_name);
            },
            .monitor_added => |e| {
                applyMonitorAdded(ctx, e.name);
                dirty.monitors = true;
            },
            .monitor_removed => |e| {
                applyMonitorRemoved(ctx, e.name);
                dirty.monitors = true;
            },
        }
    }

    if (dirty.workspaces)     publishWorkspaces(ctx);
    if (dirty.activeworkspace) publishActiveWorkspace(ctx);
    if (dirty.clients)        publishClients(ctx);
    if (dirty.monitors)       publishMonitors(ctx);
    if (dirty.activewindow)   publishActiveWindow(ctx);
}

// ---- State mutations (main thread only) ----

fn setActiveWorkspaceName(ctx: *ServiceCtx, name: []const u8) void {
    const owned = ctx.allocator.dupe(u8, name) catch return;
    ctx.allocator.free(ctx.active_workspace_name);
    ctx.active_workspace_name = owned;
}

fn setFocusedMonitorName(ctx: *ServiceCtx, name: []const u8) void {
    const owned = ctx.allocator.dupe(u8, name) catch return;
    ctx.allocator.free(ctx.focused_monitor_name);
    ctx.focused_monitor_name = owned;
}

fn findWorkspaceId(ctx: *ServiceCtx, name: []const u8) i64 {
    for (ctx.workspaces.items) |ws| {
        if (std.mem.eql(u8, ws.name, name)) return ws.id;
    }
    return 0;
}

fn applyWorkspaceSwitch(ctx: *ServiceCtx, name: []const u8) void {
    for (ctx.workspaces.items) |*ws| {
        ws.active = std.mem.eql(u8, ws.name, name);
    }
    setActiveWorkspaceName(ctx, name);

    // Update the focused monitor's recorded active workspace
    for (ctx.monitors.items) |*m| {
        if (std.mem.eql(u8, m.name, ctx.focused_monitor_name)) {
            const ws_name = ctx.allocator.dupe(u8, name) catch return;
            ctx.allocator.free(m.active_workspace_name);
            m.active_workspace_name = ws_name;
            m.active_workspace_id   = findWorkspaceId(ctx, name);
            break;
        }
    }
}

fn applyFocusedMon(ctx: *ServiceCtx, monitor: []const u8, workspace: []const u8) void {
    setFocusedMonitorName(ctx, monitor);
    setActiveWorkspaceName(ctx, workspace);

    for (ctx.workspaces.items) |*ws| {
        ws.active = std.mem.eql(u8, ws.name, workspace);
    }
    for (ctx.monitors.items) |*m| {
        m.focused = std.mem.eql(u8, m.name, monitor);
        if (m.focused) {
            const ws_name = ctx.allocator.dupe(u8, workspace) catch continue;
            ctx.allocator.free(m.active_workspace_name);
            m.active_workspace_name = ws_name;
            m.active_workspace_id   = findWorkspaceId(ctx, workspace);
        }
    }
}

fn applyActiveWindow(ctx: *ServiceCtx, class: []const u8, title: []const u8) void {
    const c = ctx.allocator.dupe(u8, class) catch return;
    const t = ctx.allocator.dupe(u8, title) catch { ctx.allocator.free(c); return; };
    ctx.allocator.free(ctx.active_window_class);
    ctx.allocator.free(ctx.active_window_title);
    ctx.active_window_class = c;
    ctx.active_window_title = t;
}

fn applyOpenWindow(ctx: *ServiceCtx, address: []const u8, workspace: []const u8, class: []const u8, title: []const u8) void {
    // Idempotent: ignore if already tracked (e.g. reconnect race)
    for (ctx.clients.items) |cl| {
        if (std.mem.eql(u8, cl.address, address)) return;
    }

    const addr = ctx.allocator.dupe(u8, address) catch return;
    const cls  = ctx.allocator.dupe(u8, class) catch { ctx.allocator.free(addr); return; };
    const ttl  = ctx.allocator.dupe(u8, title) catch { ctx.allocator.free(addr); ctx.allocator.free(cls); return; };
    const wsn  = ctx.allocator.dupe(u8, workspace) catch {
        ctx.allocator.free(addr); ctx.allocator.free(cls); ctx.allocator.free(ttl);
        return;
    };

    ctx.clients.append(ctx.allocator, .{
        .address        = addr,
        .class          = cls,
        .title          = ttl,
        .workspace_name = wsn,
    }) catch {
        ctx.allocator.free(addr);
        ctx.allocator.free(cls);
        ctx.allocator.free(ttl);
        ctx.allocator.free(wsn);
        return;
    };

    for (ctx.workspaces.items) |*ws| {
        if (std.mem.eql(u8, ws.name, workspace)) { ws.windows += 1; break; }
    }
}

fn applyCloseWindow(ctx: *ServiceCtx, address: []const u8) void {
    for (ctx.clients.items, 0..) |cl, i| {
        if (!std.mem.eql(u8, cl.address, address)) continue;

        for (ctx.workspaces.items) |*ws| {
            if (std.mem.eql(u8, ws.name, cl.workspace_name)) {
                if (ws.windows > 0) ws.windows -= 1;
                break;
            }
        }
        ctx.allocator.free(cl.address);
        ctx.allocator.free(cl.class);
        ctx.allocator.free(cl.title);
        ctx.allocator.free(cl.workspace_name);
        _ = ctx.clients.swapRemove(i);
        return;
    }
}

fn applyCreateWorkspace(ctx: *ServiceCtx, name: []const u8) void {
    for (ctx.workspaces.items) |ws| {
        if (std.mem.eql(u8, ws.name, name)) return; // already known
    }
    const n = ctx.allocator.dupe(u8, name) catch return;
    const m = ctx.allocator.dupe(u8, "") catch { ctx.allocator.free(n); return; };
    ctx.workspaces.append(ctx.allocator, .{
        .id      = 0, // ID unknown from event; corrected on next focusedmon/workspace
        .name    = n,
        .monitor = m,
        .windows = 0,
        .active  = false,
    }) catch { ctx.allocator.free(n); ctx.allocator.free(m); };
}

fn applyDestroyWorkspace(ctx: *ServiceCtx, name: []const u8) void {
    for (ctx.workspaces.items, 0..) |ws, i| {
        if (!std.mem.eql(u8, ws.name, name)) continue;
        ctx.allocator.free(ws.name);
        ctx.allocator.free(ws.monitor);
        _ = ctx.workspaces.swapRemove(i);
        return;
    }
}

fn applyMonitorAdded(ctx: *ServiceCtx, name: []const u8) void {
    for (ctx.monitors.items) |m| {
        if (std.mem.eql(u8, m.name, name)) return; // already tracked
    }
    const n  = ctx.allocator.dupe(u8, name) catch return;
    const ws = ctx.allocator.dupe(u8, "") catch { ctx.allocator.free(n); return; };
    ctx.monitors.append(ctx.allocator, .{
        .id                    = 0,
        .name                  = n,
        .active_workspace_id   = 0,
        .active_workspace_name = ws,
        .focused               = false,
    }) catch { ctx.allocator.free(n); ctx.allocator.free(ws); };
}

fn applyMonitorRemoved(ctx: *ServiceCtx, name: []const u8) void {
    for (ctx.monitors.items, 0..) |m, i| {
        if (!std.mem.eql(u8, m.name, name)) continue;
        ctx.allocator.free(m.name);
        ctx.allocator.free(m.active_workspace_name);
        _ = ctx.monitors.swapRemove(i);
        return;
    }
}

// ---- Hydration ingestion (main thread, called from start()) ----

fn ingestMonitors(ctx: *ServiceCtx, monitors: []const types.Monitor) !void {
    for (monitors) |m| {
        const name    = try ctx.allocator.dupe(u8, m.name);
        errdefer ctx.allocator.free(name);
        const ws_name = try ctx.allocator.dupe(u8, m.activeWorkspace.name);
        errdefer ctx.allocator.free(ws_name);

        try ctx.monitors.append(ctx.allocator, .{
            .id                    = m.id,
            .name                  = name,
            .active_workspace_id   = m.activeWorkspace.id,
            .active_workspace_name = ws_name,
            .focused               = m.focused,
        });

        if (m.focused) {
            ctx.allocator.free(ctx.focused_monitor_name);
            ctx.focused_monitor_name = try ctx.allocator.dupe(u8, m.name);
            ctx.allocator.free(ctx.active_workspace_name);
            ctx.active_workspace_name = try ctx.allocator.dupe(u8, m.activeWorkspace.name);
        }
    }
}

fn ingestWorkspaces(ctx: *ServiceCtx, workspaces: []const types.Workspace) !void {
    for (workspaces) |ws| {
        const name    = try ctx.allocator.dupe(u8, ws.name);
        errdefer ctx.allocator.free(name);
        const monitor = try ctx.allocator.dupe(u8, ws.monitor);
        errdefer ctx.allocator.free(monitor);

        try ctx.workspaces.append(ctx.allocator, .{
            .id      = ws.id,
            .name    = name,
            .monitor = monitor,
            .windows = ws.windows,
            .active  = std.mem.eql(u8, ws.name, ctx.active_workspace_name),
        });
    }
}

fn ingestClients(ctx: *ServiceCtx, clients: []const types.Client) !void {
    for (clients) |cl| {
        if (!cl.mapped) continue;

        const addr = try ctx.allocator.dupe(u8, cl.address);
        errdefer ctx.allocator.free(addr);
        const cls  = try ctx.allocator.dupe(u8, cl.class);
        errdefer ctx.allocator.free(cls);
        const ttl  = try ctx.allocator.dupe(u8, cl.title);
        errdefer ctx.allocator.free(ttl);
        const wsn  = try ctx.allocator.dupe(u8, cl.workspace.name);
        errdefer ctx.allocator.free(wsn);

        try ctx.clients.append(ctx.allocator, .{
            .address        = addr,
            .class          = cls,
            .title          = ttl,
            .workspace_name = wsn,
        });
    }
}

// ---- Publish helpers (main thread; use arena for ephemeral JSON trees) ----

fn publishAll(ctx: *ServiceCtx) void {
    publishWorkspaces(ctx);
    publishActiveWorkspace(ctx);
    publishClients(ctx);
    publishMonitors(ctx);
    publishActiveWindow(ctx);
}

fn publishWorkspaces(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr: std.json.Array = .init(a);
    for (ctx.workspaces.items) |ws| {
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "id",      .{ .integer = ws.id })              catch continue;
        obj.put(a, "name",    .{ .string  = ws.name })            catch continue;
        obj.put(a, "monitor", .{ .string  = ws.monitor })         catch continue;
        obj.put(a, "windows", .{ .integer = @as(i64, ws.windows) }) catch continue;
        obj.put(a, "active",  .{ .bool    = ws.active })          catch continue;
        arr.append(.{ .object = obj }) catch continue;
    }
    var root: std.json.ObjectMap = .empty;
    root.put(a, "workspaces", .{ .array = arr }) catch return;
    ctx.broker.publish("hyprland.workspaces", .{ .object = root }) catch |err|
        log.warn("publish hyprland.workspaces: {s}", .{@errorName(err)});
}

fn publishActiveWorkspace(ctx: *ServiceCtx) void {
    var id: i64 = 0;
    var monitor: []const u8 = "";
    for (ctx.workspaces.items) |ws| {
        if (ws.active) { id = ws.id; monitor = ws.monitor; break; }
    }

    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "id",      .{ .integer = id })                          catch return;
    obj.put(a, "name",    .{ .string  = ctx.active_workspace_name })   catch return;
    obj.put(a, "monitor", .{ .string  = monitor })                     catch return;
    ctx.broker.publish("hyprland.activeworkspace", .{ .object = obj }) catch |err|
        log.warn("publish hyprland.activeworkspace: {s}", .{@errorName(err)});
}

fn publishClients(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr: std.json.Array = .init(a);
    for (ctx.clients.items) |cl| {
        var ws_id: i64 = 0;
        for (ctx.workspaces.items) |ws| {
            if (std.mem.eql(u8, ws.name, cl.workspace_name)) { ws_id = ws.id; break; }
        }
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "address",       .{ .string  = cl.address })        catch continue;
        obj.put(a, "class",         .{ .string  = cl.class })          catch continue;
        obj.put(a, "title",         .{ .string  = cl.title })          catch continue;
        obj.put(a, "workspaceId",   .{ .integer = ws_id })             catch continue;
        obj.put(a, "workspaceName", .{ .string  = cl.workspace_name }) catch continue;
        arr.append(.{ .object = obj }) catch continue;
    }
    var root: std.json.ObjectMap = .empty;
    root.put(a, "clients", .{ .array = arr }) catch return;
    ctx.broker.publish("hyprland.clients", .{ .object = root }) catch |err|
        log.warn("publish hyprland.clients: {s}", .{@errorName(err)});
}

fn publishMonitors(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr: std.json.Array = .init(a);
    for (ctx.monitors.items) |m| {
        var obj: std.json.ObjectMap = .empty;
        obj.put(a, "id",                   .{ .integer = m.id })                        catch continue;
        obj.put(a, "name",                 .{ .string  = m.name })                      catch continue;
        obj.put(a, "activeWorkspaceId",    .{ .integer = m.active_workspace_id })        catch continue;
        obj.put(a, "activeWorkspaceName",  .{ .string  = m.active_workspace_name })      catch continue;
        obj.put(a, "focused",              .{ .bool    = m.focused })                    catch continue;
        arr.append(.{ .object = obj }) catch continue;
    }
    var root: std.json.ObjectMap = .empty;
    root.put(a, "monitors", .{ .array = arr }) catch return;
    ctx.broker.publish("hyprland.monitors", .{ .object = root }) catch |err|
        log.warn("publish hyprland.monitors: {s}", .{@errorName(err)});
}

fn publishActiveWindow(ctx: *ServiceCtx) void {
    var arena = std.heap.ArenaAllocator.init(ctx.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "class", .{ .string = ctx.active_window_class }) catch return;
    obj.put(a, "title", .{ .string = ctx.active_window_title }) catch return;
    ctx.broker.publish("hyprland.activewindow", .{ .object = obj }) catch |err|
        log.warn("publish hyprland.activewindow: {s}", .{@errorName(err)});
}
