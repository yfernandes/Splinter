// Hyprland service module — the first concrete instance of the service-module pattern.
//
// Threading contract (M01-T02):
//   The socket reader thread copies event data into a mutex-protected queue, then
//   schedules drain() on the GLib main loop via shell_schedule_idle().  All state
//   mutation and broker.publish() calls happen inside drain(), on the main loop.
//
// Hyprland 0.55 socket protocol change:
//   The old text protocol (`dispatch workspace 3`) was replaced by a Lua evaluator.
//   Every command sent to .socket.sock is now wrapped in `return hl.dispatch(...)` and
//   evaluated as Lua. The `hyprland.dispatch` IPC command therefore takes a raw Lua
//   dispatch expression in its `cmd` field, e.g.:
//     hl.dsp.focus({ workspace = 3 })   -- switch to workspace 3 by numeric ID
//     hl.dsp.window.close()             -- close active window
//   See docs/hyprland-compat.md for the full migration notes and common expressions.

const std = @import("std");
const seam = @cImport({
    @cInclude("shell.h");
});
const broker_mod = @import("../../core/ipc/broker.zig");
const event_queue = @import("event_queue.zig");
const publish = @import("publish.zig");
const socket_mod = @import("socket.zig");
const state_mod = @import("state.zig");
const types = @import("types.zig");

const log = std.log.scoped(.hyprland);

const ServiceCtx = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    socket_dir: []const u8,
    state: state_mod.State,

    // Cross-thread event queue (std.atomic.Mutex is Zig 0.16's spinlock).
    queue_mu: std.atomic.Mutex,
    pending: std.ArrayList(event_queue.QueuedEvent),
};

fn deinitCtx(ctx: *ServiceCtx) void {
    const a = ctx.allocator;

    a.free(ctx.socket_dir);

    for (ctx.pending.items) |ev| event_queue.free(a, ev);
    ctx.pending.deinit(a);

    ctx.state.deinit();
}

pub const HyprlandService = struct {
    ctx: *ServiceCtx,
    reader: socket_mod.Reader,

    /// Start the Hyprland service: hydrate state from j/ queries and begin listening
    /// to the event socket.  Returns error.NotRunningUnderHyprland if the env var
    /// HYPRLAND_INSTANCE_SIGNATURE is absent.
    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !HyprlandService {
        const socket_dir = try socket_mod.resolveSocketDir(allocator);
        defer allocator.free(socket_dir);

        var initial = try socket_mod.hydrate(allocator, socket_dir);
        defer initial.deinit();

        const ctx = try allocator.create(ServiceCtx);
        errdefer allocator.destroy(ctx);

        const owned_socket_dir = try allocator.dupe(u8, socket_dir);
        var ctx_initialized = false;
        errdefer if (!ctx_initialized) allocator.free(owned_socket_dir);
        var state = try state_mod.State.init(allocator);
        errdefer if (!ctx_initialized) state.deinit();

        ctx.* = .{
            .allocator = allocator,
            .broker = broker,
            .socket_dir = owned_socket_dir,
            .state = state,
            .queue_mu = .unlocked,
            .pending = .empty,
        };
        ctx_initialized = true;
        errdefer deinitCtx(ctx);

        try ctx.state.ingestMonitors(initial.monitors.value);
        try ctx.state.ingestWorkspaces(initial.workspaces.value);
        try ctx.state.ingestClients(initial.clients.value);

        publish.all(allocator, broker, &ctx.state);

        try broker.registerCommand("hyprland.dispatch", .{
            .context = ctx,
            .call = handleDispatch,
        });

        const reader = try socket_mod.Reader.start(allocator, socket_dir, .{
            .context = ctx,
            .call = onEvent,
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

// Issues `dispatch <cmd>` on the request socket where cmd is a full Lua
// dispatch expression (e.g. `hl.dsp.focus({ workspace = "3" })`).
fn handleDispatch(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const cmd_expr = payload.object.get("cmd").?.string;

    const cmd = try std.fmt.allocPrint(allocator, "dispatch {s}", .{cmd_expr});
    defer allocator.free(cmd);

    const response = try socket_mod.request(allocator, ctx.socket_dir, cmd);
    defer allocator.free(response);

    const ok = std.mem.startsWith(u8, response, "ok");
    if (!ok) log.warn("hyprland dispatch '{s}' replied: {s}", .{ cmd_expr, response });

    var result: std.json.ObjectMap = .empty;
    errdefer result.deinit(allocator);
    const ok_key = try allocator.dupe(u8, "ok");
    errdefer allocator.free(ok_key);
    try result.put(allocator, ok_key, .{ .bool = ok });
    return .{ .object = result };
}

fn onEvent(context: *anyopaque, event: types.Event) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    const queued = event_queue.dupe(ctx.allocator, event) catch |err| {
        log.warn("OOM copying hyprland event: {s}", .{@errorName(err)});
        return;
    };
    const qev = queued orelse return;

    while (!ctx.queue_mu.tryLock()) {}
    ctx.pending.append(ctx.allocator, qev) catch {
        ctx.queue_mu.unlock();
        event_queue.free(ctx.allocator, qev);
        log.warn("OOM appending hyprland event to queue", .{});
        return;
    };
    ctx.queue_mu.unlock();

    // Multiple idle callbacks for the same ctx are fine: each drain atomically
    // swaps pending events and processes whatever has accumulated.
    seam.shell_schedule_idle(drainCallback, @ptrCast(ctx));
}

fn drainCallback(ctx_ptr: ?*anyopaque) callconv(.c) void {
    drain(@ptrCast(@alignCast(ctx_ptr.?)));
}

fn drain(ctx: *ServiceCtx) void {
    while (!ctx.queue_mu.tryLock()) {}
    const events = ctx.pending.toOwnedSlice(ctx.allocator) catch {
        ctx.queue_mu.unlock();
        return;
    };
    ctx.queue_mu.unlock();
    defer {
        for (events) |ev| event_queue.free(ctx.allocator, ev);
        ctx.allocator.free(events);
    }

    var dirty: Dirty = .{};
    for (events) |ev| applyEvent(ctx, ev, &dirty);

    if (dirty.workspaces) publish.workspaces(ctx.allocator, ctx.broker, &ctx.state);
    if (dirty.activeworkspace) publish.activeWorkspace(ctx.allocator, ctx.broker, &ctx.state);
    if (dirty.clients) publish.clients(ctx.allocator, ctx.broker, &ctx.state);
    if (dirty.monitors) publish.monitors(ctx.allocator, ctx.broker, &ctx.state);
    if (dirty.activewindow) publish.activeWindow(ctx.allocator, ctx.broker, &ctx.state);
}

const Dirty = struct {
    workspaces: bool = false,
    activeworkspace: bool = false,
    clients: bool = false,
    monitors: bool = false,
    activewindow: bool = false,
};

fn applyEvent(ctx: *ServiceCtx, ev: event_queue.QueuedEvent, dirty: *Dirty) void {
    switch (ev) {
        .workspace => |e| {
            ctx.state.applyWorkspaceSwitch(e.name);
            dirty.workspaces = true;
            dirty.activeworkspace = true;
            dirty.monitors = true;
        },
        .focused_mon => |e| {
            ctx.state.applyFocusedMon(e.monitor, e.workspace);
            dirty.monitors = true;
            dirty.workspaces = true;
            dirty.activeworkspace = true;
        },
        .active_window => |e| {
            ctx.state.applyActiveWindow(e.class, e.title);
            dirty.activewindow = true;
        },
        .open_window => |e| {
            ctx.state.applyOpenWindow(e.address, e.workspace, e.class, e.title);
            dirty.clients = true;
            dirty.workspaces = true;
        },
        .close_window => |e| {
            ctx.state.applyCloseWindow(e.address);
            dirty.clients = true;
            dirty.workspaces = true;
        },
        .create_workspace => |e| {
            ctx.state.applyCreateWorkspace(e.name);
            dirty.workspaces = true;
        },
        .destroy_workspace => |e| {
            const was_active = std.mem.eql(u8, e.name, ctx.state.active_workspace_name);
            ctx.state.applyDestroyWorkspace(e.name);
            dirty.workspaces = true;
            dirty.activeworkspace = dirty.activeworkspace or was_active;
        },
        .monitor_added => |e| {
            ctx.state.applyMonitorAdded(e.name);
            dirty.monitors = true;
        },
        .monitor_removed => |e| {
            ctx.state.applyMonitorRemoved(e.name);
            dirty.monitors = true;
        },
    }
}
