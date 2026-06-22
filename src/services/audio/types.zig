const std = @import("std");

pub const AudioKind = enum {
    sink,
    source,
    stream,
};

pub const AudioNode = struct {
    id: u32,
    name: []const u8,
    nick: []const u8,
    kind: AudioKind,
    volume: f64,
    muted: bool,
};

/// Convert a linear PipeWire volume (max of channelVolumes) to a perceptual
/// 0–1 value for the UI. Cube root gives equal loudness steps.
pub fn perceptualVolume(linear: f32) f64 {
    if (linear <= 0.0) return 0.0;
    return std.math.cbrt(@as(f64, @floatCast(linear)));
}

/// Convert a UI perceptual value back to the linear volume PipeWire expects.
/// Clamped to [0, 1.5] to allow slight amplification like most audio UIs.
pub fn linearVolume(perceptual: f64) f32 {
    const v = perceptual * perceptual * perceptual;
    return @floatCast(std.math.clamp(v, 0.0, 1.5));
}

test "perceptual volume round-trips" {
    const cases = [_]f32{ 0.0, 0.125, 0.5, 1.0 };
    for (cases) |linear| {
        const visual = perceptualVolume(linear);
        const back = linearVolume(visual);
        try std.testing.expectApproxEqAbs(linear, back, 1e-6);
    }
}

test "perceptual volume boundary values" {
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), perceptualVolume(0.0), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), perceptualVolume(1.0), 1e-9);
    // cbrt(0.5) ≈ 0.7937
    try std.testing.expectApproxEqAbs(@as(f64, 0.7937005259840997), perceptualVolume(0.5), 1e-9);
}

test "linear volume clamps to ceiling" {
    try std.testing.expectEqual(@as(f32, 1.5), linearVolume(2.0));
    try std.testing.expectEqual(@as(f32, 0.0), linearVolume(-1.0));
}
