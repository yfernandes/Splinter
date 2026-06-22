const std = @import("std");

pub fn normalizeBattery(percent: u8) f64 {
    return @as(f64, @floatFromInt(@min(percent, 100))) / 100.0;
}

pub fn parentAdapterPath(device_path: []const u8) ?[]const u8 {
    const marker = "/dev_";
    const idx = std.mem.lastIndexOf(u8, device_path, marker) orelse return null;
    if (idx == 0) return null;
    return device_path[0..idx];
}

test "normalizes BlueZ battery percentage" {
    try std.testing.expectEqual(@as(f64, 0.0), normalizeBattery(0));
    try std.testing.expectEqual(@as(f64, 0.57), normalizeBattery(57));
    try std.testing.expectEqual(@as(f64, 1.0), normalizeBattery(100));
}

test "finds BlueZ device parent adapter path" {
    try std.testing.expectEqualStrings("/org/bluez/hci0", parentAdapterPath("/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF").?);
    try std.testing.expect(parentAdapterPath("/org/bluez/hci0") == null);
}
