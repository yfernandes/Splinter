const std = @import("std");
const broker_mod = @import("../../core/ipc/broker.zig");
const sysfs = @import("sysfs.zig");

const log = std.log.scoped(.brightness);

pub fn reading(
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    channel: []const u8,
    value: sysfs.Reading,
) void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var obj: std.json.ObjectMap = .empty;
    obj.put(a, "value", .{ .float = value.value }) catch return;
    obj.put(a, "raw", .{ .integer = value.raw }) catch return;
    obj.put(a, "max", .{ .integer = value.max }) catch return;
    obj.put(a, "device", .{ .string = value.device }) catch return;

    broker.publish(channel, .{ .object = obj }) catch |err|
        log.warn("publish {s}: {s}", .{ channel, @errorName(err) });
}
