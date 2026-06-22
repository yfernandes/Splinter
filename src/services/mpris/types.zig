const std = @import("std");

pub const PlaybackStatus = enum {
    playing,
    paused,
    stopped,

    pub fn fromString(s: []const u8) PlaybackStatus {
        if (std.mem.eql(u8, s, "Playing")) return .playing;
        if (std.mem.eql(u8, s, "Paused")) return .paused;
        return .stopped;
    }

    pub fn jsonName(self: PlaybackStatus) []const u8 {
        return switch (self) {
            .playing => "Playing",
            .paused => "Paused",
            .stopped => "Stopped",
        };
    }
};

test "PlaybackStatus.fromString" {
    try std.testing.expectEqual(PlaybackStatus.playing, PlaybackStatus.fromString("Playing"));
    try std.testing.expectEqual(PlaybackStatus.paused, PlaybackStatus.fromString("Paused"));
    try std.testing.expectEqual(PlaybackStatus.stopped, PlaybackStatus.fromString("Stopped"));
    try std.testing.expectEqual(PlaybackStatus.stopped, PlaybackStatus.fromString("unknown"));
}

test "PlaybackStatus.jsonName round-trips" {
    const statuses = [_]PlaybackStatus{ .playing, .paused, .stopped };
    for (statuses) |s| {
        try std.testing.expectEqual(s, PlaybackStatus.fromString(s.jsonName()));
    }
}
