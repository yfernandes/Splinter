const std = @import("std");
const c = @cImport({
    @cInclude("shell.h");
});
const config = @import("core/config/config.zig");
const logger = @import("core/log/log.zig");

pub const std_options: std.Options = .{
    .log_level = .debug,
    .logFn = logger.stdLogFn,
};

const log = logger.scoped(.main);

// `export fn` (not `pub fn main`) avoids pulling in Zig's start.zig/_start,
// which would collide with crt1.o's _start when zig cc links the final binary.
export fn main() c_int {
    // Config lives for the process lifetime; don't defer-deinit the arena.
    var config_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const cfg = config.load(config_arena.allocator()) catch |err| {
        std.log.err("failed to load config: {s}", .{@errorName(err)});
        return 1;
    };
    logger.setLevel(configuredLogLevel(cfg.log_level));
    log.debug("log level set to {t}", .{cfg.log_level});

    c.shell_run();
    return 0;
}

fn configuredLogLevel(level: config.LogLevel) std.log.Level {
    return switch (level) {
        .err => .err,
        .warn => .warn,
        .info => .info,
        .debug => .debug,
    };
}
