const std = @import("std");

// Zig 0.16's built-in ELF linker doesn't handle R_X86_64_PC64 relocations in
// crt1.o:.sframe produced by GCC 16, and -flld causes LLD to segfault via
// build-exe.  `zig cc` (clang driver mode) uses LLD in a compatible way and
// links successfully, so we drive compilation through addSystemCommand.
//
// Source discovery: the C seam is globbed as `src/c/*.c` by the shell, so adding
// a file under src/c/ needs no edit here.  (We chose the shell glob over a
// configure-time std.fs scan: simpler, robust across Zig versions, and the
// hermeticity gain of an in-Zig scan is negligible for this project.)

pub fn build(b: *std.Build) void {
    const zig = b.graph.zig_exe;
    const out = b.pathJoin(&.{ b.install_path, "bin", "zig-shell" });

    // System libraries resolved via pkg-config.  Append here as milestones land,
    // e.g. "libpipewire-0.3", "gio-2.0", "wayland-client", "lua-5.4".
    const pkgs = [_][]const u8{
        "gtk4",
        "gtk4-layer-shell-0",
        "webkitgtk-6.0",
    };
    const pkg_str = std.mem.join(b.allocator, " ", &pkgs) catch @panic("OOM");

    // One shell command: compile + link via `zig cc` with pkg-config inline.
    const compile = b.addSystemCommand(&.{
        "sh", "-c",
        b.fmt(
            "mkdir -p {[dir]s}/bin && " ++
                "{[zig]s} cc -std=c11 -Isrc/c " ++
                "src/c/*.c " ++
                "$(pkg-config --cflags --libs {[pkgs]s}) " ++
                "-o {[out]s}",
            .{ .dir = b.install_path, .zig = zig, .pkgs = pkg_str, .out = out },
        ),
    });
    b.getInstallStep().dependOn(&compile.step);

    const run_cmd = b.addSystemCommand(&.{out});
    run_cmd.step.dependOn(&compile.step);
    b.step("run", "Run the shell bar").dependOn(&run_cmd.step);

    // Pure-core tests. These import no GTK/C, so they link with Zig's own
    // toolchain (no libc, no GCC-16 crt1.o) and dodge the .sframe issue above —
    // no need to route them through `zig cc`. Pure modules register themselves in
    // src/test_all.zig.
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/test_all.zig"),
            .target = b.graph.host,
        }),
    });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run pure-core unit tests").dependOn(&run_tests.step);
}
