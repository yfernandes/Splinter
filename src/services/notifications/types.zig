const std = @import("std");

pub const CloseReason = enum(u32) {
    expired = 1,
    dismissed = 2,
    closed = 3,
    undefined = 4,

    pub fn jsonName(self: CloseReason) []const u8 {
        return switch (self) {
            .expired => "expired",
            .dismissed => "dismissed",
            .closed => "closed",
            .undefined => "undefined",
        };
    }
};

/// Freedesktop notification image-data and SNI pixmaps carry big-endian ARGB
/// u32 pixels. Return bytes in native u32 memory order so consumers can treat
/// each pixel as host-endian ARGB.
pub fn normalizeBigEndianArgb32InPlace(bytes: []u8) void {
    var i: usize = 0;
    while (i + 4 <= bytes.len) : (i += 4) {
        const argb: u32 =
            (@as(u32, bytes[i]) << 24) |
            (@as(u32, bytes[i + 1]) << 16) |
            (@as(u32, bytes[i + 2]) << 8) |
            @as(u32, bytes[i + 3]);
        std.mem.writeInt(u32, bytes[i..][0..4], argb, .native);
    }
}

pub fn base64DataUrl(allocator: std.mem.Allocator, mime: []const u8, bytes: []const u8) ![]u8 {
    const encoded_len = std.base64.standard.Encoder.calcSize(bytes.len);
    const prefix = try std.fmt.allocPrint(allocator, "data:{s};base64,", .{mime});
    defer allocator.free(prefix);

    const out = try allocator.alloc(u8, prefix.len + encoded_len);
    @memcpy(out[0..prefix.len], prefix);
    _ = std.base64.standard.Encoder.encode(out[prefix.len..], bytes);
    return out;
}

test "normalizes big-endian ARGB32 to native byte order" {
    var bytes = [_]u8{ 0x11, 0x22, 0x33, 0x44 };
    normalizeBigEndianArgb32InPlace(&bytes);
    const expected = switch (@import("builtin").cpu.arch.endian()) {
        .little => [_]u8{ 0x44, 0x33, 0x22, 0x11 },
        .big => [_]u8{ 0x11, 0x22, 0x33, 0x44 },
    };
    try std.testing.expectEqualSlices(u8, &expected, &bytes);
}
