const std = @import("std");

const Level = std.log.Level;

const LevelStorage = std.atomic.Value(u8);

var runtime_level = LevelStorage.init(@intFromEnum(Level.info));

pub fn scoped(comptime scope: @EnumLiteral()) type {
    return std.log.scoped(scope);
}

pub fn setLevel(level: Level) void {
    runtime_level.store(@intFromEnum(level), .monotonic);
}

pub fn currentLevel() Level {
    return @enumFromInt(runtime_level.load(.monotonic));
}

pub fn enabled(level: Level) bool {
    return @intFromEnum(level) <= @intFromEnum(currentLevel());
}

pub fn stdLogFn(
    comptime level: Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    if (!enabled(level)) return;

    var message_buf: [2048]u8 = undefined;
    const message = std.fmt.bufPrint(&message_buf, format, args) catch "<log message too long>";
    writeLine(levelText(level), @tagName(scope), message);
}

pub fn writeRuntime(level: Level, scope: []const u8, message: []const u8) void {
    if (!enabled(level)) return;
    writeLine(levelText(level), scope, message);
}

export fn zig_shell_log_from_c(level: c_int, scope_ptr: [*:0]const u8, msg_ptr: [*:0]const u8) void {
    const level_enum = levelFromC(level);
    const scope = std.mem.span(scope_ptr);
    const msg = std.mem.span(msg_ptr);
    writeRuntime(level_enum, scope, msg);
}

fn writeLine(level: []const u8, scope: []const u8, message: []const u8) void {
    const ts = wallTimestamp();
    std.debug.print("{d}.{d:0>3} {s} [{s}] {s}\n", .{
        ts.seconds,
        ts.milliseconds,
        level,
        scope,
        message,
    });
}

const Timestamp = struct {
    seconds: i64,
    milliseconds: u16,
};

fn wallTimestamp() Timestamp {
    var ts: std.os.linux.timespec = undefined;
    switch (std.os.linux.errno(std.os.linux.clock_gettime(.REALTIME, &ts))) {
        .SUCCESS => {
            return .{
                .seconds = @intCast(ts.sec),
                .milliseconds = @intCast(@divTrunc(ts.nsec, 1_000_000)),
            };
        },
        else => return .{ .seconds = 0, .milliseconds = 0 },
    }
}

fn levelText(level: Level) []const u8 {
    return switch (level) {
        .err => "err",
        .warn => "warn",
        .info => "info",
        .debug => "debug",
    };
}

fn levelFromC(level: c_int) Level {
    return switch (level) {
        0 => .err,
        1 => .warn,
        2 => .info,
        3 => .debug,
        else => .info,
    };
}

test "runtime level gates messages by severity" {
    setLevel(.warn);
    try std.testing.expect(enabled(.err));
    try std.testing.expect(enabled(.warn));
    try std.testing.expect(!enabled(.info));
    try std.testing.expect(!enabled(.debug));
    setLevel(.info);
}

test "C level mapping covers public seam levels" {
    try std.testing.expectEqual(Level.err, levelFromC(0));
    try std.testing.expectEqual(Level.warn, levelFromC(1));
    try std.testing.expectEqual(Level.info, levelFromC(2));
    try std.testing.expectEqual(Level.debug, levelFromC(3));
    try std.testing.expectEqual(Level.info, levelFromC(99));
}
