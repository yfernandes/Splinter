const std = @import("std");
const seam = @cImport({
    @cInclude("shell.h");
});
const broker_mod = @import("../../core/ipc/broker.zig");
const schema = @import("../../core/ipc/schema.zig");

const log = std.log.scoped(.popup);

const DEFAULT_URI = "app://local/popup.html";
const DEFAULT_WIDTH: c_int = 420;
const DEFAULT_HEIGHT: c_int = 280;

const ServiceCtx = struct {
    popup_handle: ?*anyopaque,
};

pub const PopupService = struct {
    ctx: *ServiceCtx,
    allocator: std.mem.Allocator,

    pub fn start(allocator: std.mem.Allocator, broker: *broker_mod.Broker) !PopupService {
        const ctx = try allocator.create(ServiceCtx);
        ctx.* = .{ .popup_handle = null };

        try broker.registerCommand("shell.popup.open", .{ .context = ctx, .call = handleOpen });
        try broker.registerCommand("shell.popup.close", .{ .context = ctx, .call = handleClose });
        try broker.registerCommand("shell.popup.toggle", .{ .context = ctx, .call = handleToggle });

        return .{ .ctx = ctx, .allocator = allocator };
    }

    pub fn stop(self: *PopupService) void {
        self.allocator.destroy(self.ctx);
    }
};

fn okReply(allocator: std.mem.Allocator, ok: bool) !std.json.Value {
    var obj: std.json.ObjectMap = .empty;
    errdefer obj.deinit(allocator);
    try obj.put(allocator, try allocator.dupe(u8, "ok"), .{ .bool = ok });
    return .{ .object = obj };
}

fn popupDestroyCb(userdata: ?*anyopaque) callconv(.c) void {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(userdata.?));
    log.debug("popup closed by compositor — nulling handle", .{});
    ctx.popup_handle = null;
}

fn handleOpen(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));
    const args = try std.json.parseFromValue(schema.ShellPopupOpenArgs, allocator, payload, .{ .ignore_unknown_fields = true });
    defer args.deinit();

    if (ctx.popup_handle) |handle| {
        seam.shell_focus_window(handle);
    } else {
        const w: c_int = if (args.value.width) |v| @intCast(v) else DEFAULT_WIDTH;
        const h: c_int = if (args.value.height) |v| @intCast(v) else DEFAULT_HEIGHT;

        if (args.value.url) |url| {
            const uri_z = try allocator.dupeZ(u8, url);
            defer allocator.free(uri_z);
            ctx.popup_handle = seam.shell_create_popup(uri_z.ptr, w, h, popupDestroyCb, ctx);
        } else {
            ctx.popup_handle = seam.shell_create_popup(DEFAULT_URI, w, h, popupDestroyCb, ctx);
        }
    }

    return okReply(allocator, true);
}

fn handleClose(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    _ = payload;
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    if (ctx.popup_handle) |handle| {
        // shell_destroy_surface fires the destroy signal, which will call popupDestroyCb and null the handle.
        seam.shell_destroy_surface(handle);
    }

    return okReply(allocator, true);
}

fn handleToggle(context: *anyopaque, allocator: std.mem.Allocator, payload: std.json.Value) anyerror!std.json.Value {
    const ctx: *ServiceCtx = @ptrCast(@alignCast(context));

    if (ctx.popup_handle != null) {
        return handleClose(context, allocator, payload);
    } else {
        return handleOpen(context, allocator, payload);
    }
}
