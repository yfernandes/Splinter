const c = @cImport({
    @cInclude("shell.h");
});

// `export fn` (not `pub fn main`) avoids pulling in Zig's start.zig/_start,
// which would collide with crt1.o's _start when zig cc links the final binary.
export fn main() c_int {
    c.shell_run();
    return 0;
}
