const std = @import("std");

pub const BatteryState = enum {
    unknown,
    charging,
    discharging,
    empty,
    full,
    pending_charge,
    pending_discharge,

    pub fn fromUPower(raw: u32) BatteryState {
        return switch (raw) {
            1 => .charging,
            2 => .discharging,
            3 => .empty,
            4 => .full,
            5 => .pending_charge,
            6 => .pending_discharge,
            else => .unknown,
        };
    }

    pub fn jsonName(self: BatteryState) []const u8 {
        return switch (self) {
            .unknown => "unknown",
            .charging => "charging",
            .discharging => "discharging",
            .empty => "empty",
            .full => "full",
            .pending_charge => "pending_charge",
            .pending_discharge => "pending_discharge",
        };
    }
};

pub const BatterySnapshot = struct {
    present: bool = false,
    state: BatteryState = .unknown,
    percent: ?f64 = null,
    timeTo: ?i64 = null,
    rateW: ?f64 = null,
    onBattery: bool = false,
};

pub fn normalizedPercent(upower_percentage: f64) f64 {
    return std.math.clamp(upower_percentage / 100.0, 0.0, 1.0);
}

pub fn chooseTimeTo(state: BatteryState, time_to_empty: i64, time_to_full: i64) ?i64 {
    return switch (state) {
        .discharging => if (time_to_empty > 0) time_to_empty else null,
        .charging, .pending_charge => if (time_to_full > 0) time_to_full else null,
        else => null,
    };
}

test "maps UPower device states" {
    try std.testing.expectEqual(BatteryState.unknown, BatteryState.fromUPower(0));
    try std.testing.expectEqual(BatteryState.charging, BatteryState.fromUPower(1));
    try std.testing.expectEqual(BatteryState.discharging, BatteryState.fromUPower(2));
    try std.testing.expectEqual(BatteryState.empty, BatteryState.fromUPower(3));
    try std.testing.expectEqual(BatteryState.full, BatteryState.fromUPower(4));
    try std.testing.expectEqual(BatteryState.pending_charge, BatteryState.fromUPower(5));
    try std.testing.expectEqual(BatteryState.pending_discharge, BatteryState.fromUPower(6));
    try std.testing.expectEqual(BatteryState.unknown, BatteryState.fromUPower(99));
}

test "normalizes UPower percentage" {
    try std.testing.expectEqual(@as(f64, 0.0), normalizedPercent(-5.0));
    try std.testing.expectEqual(@as(f64, 0.425), normalizedPercent(42.5));
    try std.testing.expectEqual(@as(f64, 1.0), normalizedPercent(105.0));
}

test "chooses a state-appropriate time estimate" {
    try std.testing.expectEqual(@as(?i64, 120), chooseTimeTo(.discharging, 120, 300));
    try std.testing.expectEqual(@as(?i64, 300), chooseTimeTo(.charging, 120, 300));
    try std.testing.expectEqual(@as(?i64, 300), chooseTimeTo(.pending_charge, 120, 300));
    try std.testing.expectEqual(@as(?i64, null), chooseTimeTo(.full, 120, 300));
    try std.testing.expectEqual(@as(?i64, null), chooseTimeTo(.discharging, 0, 300));
}
