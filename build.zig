const std = @import("std");

// Zig 0.16's built-in ELF linker doesn't handle R_X86_64_PC64 relocations in
// crt1.o:.sframe produced by GCC 16, and -flld causes LLD to segfault via
// build-exe.  `zig cc` (clang driver mode) uses LLD in a compatible way and
// links successfully, so we drive compilation through addSystemCommand.

pub fn build(b: *std.Build) void {
    const zig = b.graph.zig_exe;
    const out = b.pathJoin(&.{ b.install_path, "bin", "zig-shell" });

    // One shell command: compile + link via `zig cc` with pkg-config inline.
    const compile = b.addSystemCommand(&.{
        "sh", "-c",
        b.fmt(
            "mkdir -p {[out_dir]s}/bin && " ++
                "{[zig]s} cc -std=c11 " ++
                "src/main.c src/shell.c " ++
                "$(pkg-config --cflags --libs gtk4 gtk4-layer-shell-0 webkitgtk-6.0) " ++
                "-o {[out]s}",
            .{ .zig = zig, .out = out, .out_dir = b.install_path },
        ),
    });
    b.getInstallStep().dependOn(&compile.step);

    const run_cmd = b.addSystemCommand(&.{out});
    run_cmd.step.dependOn(&compile.step);
    b.step("run", "Run the shell bar").dependOn(&run_cmd.step);
}
