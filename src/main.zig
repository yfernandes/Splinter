const std = @import("std");
const c = @cImport({
    @cInclude("shell.h");
});
const config = @import("core/config/config.zig");

// `export fn` (not `pub fn main`) avoids pulling in Zig's start.zig/_start,
// which would collide with crt1.o's _start when zig cc links the final binary.
export fn main() c_int {
    // Config lives for the process lifetime; don't defer-deinit the arena.
    var config_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const cfg = config.load(config_arena.allocator()) catch |err| {
        std.log.err("failed to load config: {s}", .{@errorName(err)});
        return 1;
    };
    _ = cfg; // TODO M02: pass cfg into the output manager

    c.shell_run();
    return 0;
}
