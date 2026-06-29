const std = @import("std");

// Zig 0.16's built-in ELF linker doesn't handle R_X86_64_PC64 relocations in
// crt1.o:.sframe produced by GCC 16, and -flld causes LLD to segfault via
// build-exe.  `zig cc` (clang driver mode) uses LLD in a compatible way and
// links successfully, so we drive compilation through addSystemCommand.
//
// Source discovery: C helpers live beside the Zig modules they support.  The
// final link command discovers them with `find src -name '*.c' -print` so adding
// a small helper in a semantic module does not require editing this file.

pub fn build(b: *std.Build) void {
    const zig = b.graph.zig_exe;
    const version = "0.1.0-dev";
    const out = b.pathJoin(&.{ b.install_path, "bin", "zig-shell" });
    const yaml_dep = b.dependency("zig_yaml", .{});
    const generated_ipc_types = "sdk/lib/ipc-types.ts";
    const generated_ipc_reference = "docs/ipc-reference.md";
    const dev = b.option(bool, "dev", "Enable dev mode: WebKit devtools + file-watcher auto-reload") orelse false;
    const optimize = b.standardOptimizeOption(.{});
    const zig_opt_flag = b.fmt("-O{s}", .{@tagName(optimize)});
    const c_opt_flags = cOptimizeFlags(optimize);

    // System libraries resolved via pkg-config.  Append here as milestones land.
    const pkgs = [_][]const u8{
        "gtk4",
        "gtk4-layer-shell-0",
        "webkitgtk-6.0",
        "gio-2.0",
        "libpipewire-0.3",
        "wayland-client",
        "libpng",
        "pam",
        "polkit-gobject-1",
        "polkit-agent-1",
        "lua5.4",
    };
    const pkg_str = std.mem.join(b.allocator, " ", &pkgs) catch @panic("OOM");

    // Step 1: compile src/main.zig → main.o (no linking; avoids the GCC 16
    // crt1.o/.sframe issue since build-obj never touches crt).
    //
    // Open-question result (M00-T02): `zig build-obj` links cleanly BUT only
    // when main.zig uses `export fn main() c_int` (a C-exported symbol) rather
    // than `pub fn main()`.  The latter pulls in Zig's start.zig which emits
    // its own `_start`, colliding with crt1.o's `_start` supplied by `zig cc`.
    // The `export fn` form omits start.zig entirely; crt1.o provides `_start`
    // and calls our Zig-compiled `main`.  Verified: nm main.o shows only `T main`,
    // no `_start`.
    //
    // We use individual addArg / addPrefixedFileArg calls (not a single sh -c
    // string) so the zig-yaml module path (a LazyPath resolved from the package
    // cache) can be injected without hard-coding a hash-derived path.
    const obj_out = b.cache_root.join(b.allocator, &.{ "obj", "main.o" }) catch @panic("OOM");
    const mkdir_obj = b.addSystemCommand(&.{ "mkdir", "-p", b.cache_root.join(b.allocator, &.{"obj"}) catch @panic("OOM") });
    const compile_zig = b.addSystemCommand(&.{
        zig,         "build-obj",
        "-lc",
        "--dep",     "yaml",
        "-Isrc/shell",
        "-Isrc/services/dbus",
        "-Isrc/services/audio",
        "-Isrc/services/wayland",
        "-Isrc/services/session_lock",
        "-Isrc/services/idle",
        "-Isrc/services/toplevels",
        "-Isrc/services/screencopy",
        "-Isrc/services/auth",
        "-Isrc/services/idle_inhibitor",
        zig_opt_flag,
        "-Mroot=src/main.zig",
    });
    compile_zig.addPrefixedFileArg("-Myaml=", yaml_dep.path("src/lib.zig"));
    compile_zig.addArg(b.fmt("-femit-bin={s}", .{obj_out}));
    compile_zig.step.dependOn(&mkdir_obj.step);

    // Step 2: link main.o + C helpers via `zig cc` with pkg-config inline.
    // Zig owns main(); C owns GTK/GObject/PipeWire/GIO glue.
    const dev_flag = if (dev) "-DZIG_SHELL_DEV=1" else "";
    const compile = b.addSystemCommand(&.{
        "sh", "-c",
        b.fmt(
            "mkdir -p {[dir]s}/bin && " ++
                "{[zig]s} cc -std=c11 {[c_opt]s} " ++
                "-Isrc/shell -Isrc/core/ipc -Isrc/core/assets -Isrc/core/log " ++
                "-Isrc/services/dbus -Isrc/services/audio " ++
                "-Isrc/services/wayland -Isrc/services/wayland/generated " ++
                "-Isrc/services/session_lock -Isrc/services/idle -Isrc/services/toplevels -Isrc/services/screencopy -Isrc/services/auth -Isrc/services/idle_inhibitor {[dev]s} " ++
                "$(find src -name '*.c' -print) " ++
                "{[obj]s} " ++
                "$(pkg-config --cflags --libs {[pkgs]s}) " ++
                "-o {[out]s}",
            .{ .dir = b.install_path, .zig = zig, .c_opt = c_opt_flags, .pkgs = pkg_str, .out = out, .obj = obj_out, .dev = dev_flag },
        ),
    });
    compile.step.dependOn(&compile_zig.step);
    b.getInstallStep().dependOn(&compile.step);

    const ipc_types = addIpcCodegenCommand(b, zig, generated_ipc_types, false);
    b.step("ipc-types", "Generate TypeScript IPC types from the Zig schema").dependOn(&ipc_types.step);

    const ipc_reference = addIpcDocsCommand(b, zig, generated_ipc_reference, false);
    b.step("ipc-reference", "Generate Markdown IPC reference from the Zig schema").dependOn(&ipc_reference.step);

    const check_ipc_types = addIpcCodegenCommand(b, zig, generated_ipc_types, true);
    check_ipc_types.step.dependOn(&ipc_types.step);
    b.step("check-ipc-types", "Verify generated TypeScript IPC types are in sync").dependOn(&check_ipc_types.step);

    const check_ipc_reference = addIpcDocsCommand(b, zig, generated_ipc_reference, true);
    check_ipc_reference.step.dependOn(&ipc_reference.step);
    b.step("check-ipc-reference", "Verify generated Markdown IPC reference is in sync").dependOn(&check_ipc_reference.step);

    // Bundle the reference shell UI (requires npm / esbuild in shell/).
    // Run `zig build shell` once before `zig build run` to produce shell/dist/main.js.
    const shell_install = b.addSystemCommand(&.{ "npm", "install", "--prefix", "shell" });
    const shell_build = b.addSystemCommand(&.{ "npm", "run", "build", "--prefix", "shell" });
    shell_build.step.dependOn(&shell_install.step);
    b.step("shell", "Bundle the reference shell UI (requires npm)").dependOn(&shell_build.step);

    const run_cmd = b.addSystemCommand(&.{out});
    if (dev) run_cmd.setEnvironmentVariable("ZIG_SHELL_DEV", "1");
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
    tests.root_module.addImport("yaml", yaml_dep.module("yaml"));
    const run_tests = b.addRunArtifact(tests);
    run_tests.step.dependOn(&check_ipc_types.step);
    run_tests.step.dependOn(&check_ipc_reference.step);
    b.step("test", "Run pure-core unit tests").dependOn(&run_tests.step);

    // shell-ctl: thin IPC CLI client.  Pure Zig, no C or libc, so it avoids the
    // GCC-16 crt1.o/.sframe issue that forces zig-shell itself through `zig cc`.
    const cli_envelope_mod = b.createModule(.{
        .root_source_file = b.path("src/core/ipc/envelope.zig"),
        .target = b.graph.host,
    });
    const cli_exe = b.addExecutable(.{
        .name = "shell-ctl",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cli/main.zig"),
            .target = b.graph.host,
        }),
    });
    cli_exe.root_module.addImport("envelope", cli_envelope_mod);
    b.step("cli", "Build shell-ctl IPC client").dependOn(&cli_exe.step);

    const dist_dir = b.pathJoin(&.{ b.install_path, "dist" });
    const mkdir_dist = b.addSystemCommand(&.{ "mkdir", "-p", dist_dir });

    const sdk_archive = b.pathJoin(&.{ dist_dir, b.fmt("zig-shell-sdk-{s}.tar.gz", .{version}) });
    const sdk_dist = b.addSystemCommand(&.{
        "sh", "-c",
        b.fmt(
            "rm -f '{[archive]s}' && tar --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner " ++
                "-czf '{[archive]s}' --transform='s,^sdk,zig-shell-sdk-{[version]s},' " ++
                "sdk/README.md sdk/package.json sdk/tsconfig.json sdk/lib sdk/fixtures",
            .{ .archive = sdk_archive, .version = version },
        ),
    });
    sdk_dist.step.dependOn(&mkdir_dist.step);
    sdk_dist.step.dependOn(&ipc_types.step);
    b.step("sdk-dist", "Create the versioned SDK release tarball").dependOn(&sdk_dist.step);

    const reference_archive = b.pathJoin(&.{ dist_dir, b.fmt("zig-shell-reference-{s}.tar.gz", .{version}) });
    const reference_dist = b.addSystemCommand(&.{
        "sh", "-c",
        b.fmt(
            "rm -f '{[archive]s}' && tar --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner " ++
                "--exclude='shell/node_modules' --exclude='shell/.gitignore' " ++
                "-czf '{[archive]s}' --transform='s,^shell,zig-shell-reference-{[version]s},' shell",
            .{ .archive = reference_archive, .version = version },
        ),
    });
    reference_dist.step.dependOn(&mkdir_dist.step);
    reference_dist.step.dependOn(&shell_build.step);
    b.step("reference-dist", "Create the standalone reference bundle tarball").dependOn(&reference_dist.step);

    const package_step = b.step("package", "Create SDK and reference bundle release artifacts");
    package_step.dependOn(&sdk_dist.step);
    package_step.dependOn(&reference_dist.step);
}

fn addIpcCodegenCommand(
    b: *std.Build,
    zig: []const u8,
    generated_ipc_types: []const u8,
    check: bool,
) *std.Build.Step.Run {
    var argv: std.ArrayList([]const u8) = .empty;
    argv.appendSlice(b.allocator, &.{
        zig,
        "run",
        "--dep",
        "schema",
        "--dep",
        "envelope",
        "-Mroot=src/tools/ipc_codegen.zig",
        "-Mschema=src/core/ipc/schema.zig",
        "-Menvelope=src/core/ipc/envelope.zig",
        "--",
    }) catch @panic("OOM");
    if (check) argv.append(b.allocator, "--check") catch @panic("OOM");
    argv.append(b.allocator, generated_ipc_types) catch @panic("OOM");
    return b.addSystemCommand(argv.items);
}

fn addIpcDocsCommand(
    b: *std.Build,
    zig: []const u8,
    generated_ipc_reference: []const u8,
    check: bool,
) *std.Build.Step.Run {
    var argv: std.ArrayList([]const u8) = .empty;
    argv.appendSlice(b.allocator, &.{
        zig,
        "run",
        "--dep",
        "schema",
        "--dep",
        "envelope",
        "-Mroot=src/tools/ipc_codegen.zig",
        "-Mschema=src/core/ipc/schema.zig",
        "-Menvelope=src/core/ipc/envelope.zig",
        "--",
        "--markdown",
    }) catch @panic("OOM");
    if (check) argv.append(b.allocator, "--check") catch @panic("OOM");
    argv.append(b.allocator, generated_ipc_reference) catch @panic("OOM");
    return b.addSystemCommand(argv.items);
}

fn cOptimizeFlags(optimize: std.builtin.OptimizeMode) []const u8 {
    return switch (optimize) {
        .Debug => "-O0 -g",
        .ReleaseSafe => "-O2 -DNDEBUG",
        .ReleaseFast => "-O3 -DNDEBUG",
        .ReleaseSmall => "-Os -DNDEBUG",
    };
}
