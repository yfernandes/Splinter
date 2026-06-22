const std = @import("std");

pub const DEVICE_TYPE_ETHERNET: u32 = 1;
pub const DEVICE_TYPE_WIFI: u32 = 2;

pub const NM_802_11_AP_FLAGS_PRIVACY: u32 = 0x1;

pub const ApSecurity = enum {
    open,
    wep,
    wpa,

    pub fn jsonName(self: ApSecurity) []const u8 {
        return switch (self) {
            .open => "open",
            .wep => "wep",
            .wpa => "wpa",
        };
    }
};

pub fn classifyApSecurity(flags: u32, wpa_flags: u32, rsn_flags: u32) ApSecurity {
    if (wpa_flags != 0 or rsn_flags != 0) return .wpa;
    if ((flags & NM_802_11_AP_FLAGS_PRIVACY) != 0) return .wep;
    return .open;
}

pub fn normalizeStrength(strength: u8) f64 {
    return @as(f64, @floatFromInt(@min(strength, 100))) / 100.0;
}

pub fn deviceKind(device_type: u32) ?[]const u8 {
    return switch (device_type) {
        DEVICE_TYPE_ETHERNET => "ethernet",
        DEVICE_TYPE_WIFI => "wifi",
        else => null,
    };
}

test "classifies NetworkManager AP security flags" {
    try std.testing.expectEqual(ApSecurity.open, classifyApSecurity(0, 0, 0));
    try std.testing.expectEqual(ApSecurity.wep, classifyApSecurity(NM_802_11_AP_FLAGS_PRIVACY, 0, 0));
    try std.testing.expectEqual(ApSecurity.wpa, classifyApSecurity(0, 1, 0));
    try std.testing.expectEqual(ApSecurity.wpa, classifyApSecurity(NM_802_11_AP_FLAGS_PRIVACY, 0, 1));
}

test "normalizes WiFi signal strength" {
    try std.testing.expectEqual(@as(f64, 0.0), normalizeStrength(0));
    try std.testing.expectEqual(@as(f64, 0.42), normalizeStrength(42));
    try std.testing.expectEqual(@as(f64, 1.0), normalizeStrength(100));
}
