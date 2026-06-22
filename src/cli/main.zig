const std = @import("std");
const posix = std.posix;
const envelope_mod = @import("envelope");

const Envelope = envelope_mod.Envelope;
const Stringify = std.json.Stringify;

const DEFAULT_SOCKET_SUBPATH = "zig-shell/ipc.sock";
const DEFAULT_FALLBACK_SOCKET = "/tmp/zig-shell/ipc.sock";
const READ_BUF_SIZE = 65536;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var socket_override: ?[]const u8 = null;
    var json_mode = false;
    var positional: std.ArrayList([]const u8) = .empty;
    defer positional.deinit(allocator);

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--socket") or std.mem.eql(u8, arg, "-s")) {
            i += 1;
            if (i >= args.len) {
                try die("--socket requires a path argument\n", .{});
            }
            socket_override = args[i];
        } else if (std.mem.eql(u8, arg, "--json") or std.mem.eql(u8, arg, "-j")) {
            json_mode = true;
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try printHelp();
            return;
        } else if (std.mem.startsWith(u8, arg, "-")) {
            try die("unknown flag: {s}\n", .{arg});
        } else {
            try positional.append(allocator, arg);
        }
    }

    if (positional.items.len == 0) {
        try printHelp();
        return;
    }

    const subcommand = positional.items[0];

    if (std.mem.eql(u8, subcommand, "help")) {
        try printHelp();
        return;
    }

    if (positional.items.len < 2) {
        try die("usage: shell-ctl {s} <channel>\n", .{subcommand});
    }

    const channel = positional.items[1];

    const socket_path = resolveSocketPath(allocator, socket_override, init.minimal.environ) catch DEFAULT_FALLBACK_SOCKET;
    defer if (socket_override == null) allocator.free(socket_path);

    const fd = connectSocket(socket_path) catch |err| {
        switch (err) {
            error.ConnectionRefused => {
                try writeStderr("daemon not running — is zig-shell started? (tried {s})\n", .{socket_path});
                std.process.exit(1);
            },
            else => {
                try writeStderr("cannot connect to {s}: {s}\n", .{ socket_path, @errorName(err) });
                std.process.exit(1);
            },
        }
    };
    defer std.Io.Threaded.closeFd(fd);

    if (std.mem.eql(u8, subcommand, "dispatch")) {
        const payload_str: ?[]const u8 = if (positional.items.len > 2) positional.items[2] else null;
        try cmdDispatch(allocator, fd, channel, payload_str, json_mode);
    } else if (std.mem.eql(u8, subcommand, "get")) {
        try cmdGet(allocator, fd, channel, json_mode);
    } else if (std.mem.eql(u8, subcommand, "subscribe")) {
        try cmdSubscribe(allocator, fd, channel);
    } else {
        try die("unknown subcommand: {s}\n", .{subcommand});
    }
}

// --- subcommands ---

fn cmdDispatch(
    allocator: std.mem.Allocator,
    fd: posix.fd_t,
    channel: []const u8,
    payload_str: ?[]const u8,
    json_mode: bool,
) !void {
    const payload: std.json.Value = if (payload_str) |s| blk: {
        const parsed = std.json.parseFromSlice(std.json.Value, allocator, s, .{}) catch |err| {
            try die("invalid JSON payload: {s}\n", .{@errorName(err)});
            unreachable;
        };
        defer parsed.deinit();
        break :blk parsed.value;
    } else .{ .object = .empty };

    const correlation_id = "ctl-1";
    const env = Envelope{
        .type = .command,
        .channel = channel,
        .id = correlation_id,
        .payload = payload,
    };

    const bytes = env.stringify(allocator) catch |err| {
        try die("failed to serialize command: {s}\n", .{@errorName(err)});
        unreachable;
    };
    defer allocator.free(bytes);

    try socketWriteLine(fd, bytes);

    // Read lines until we see a reply or error with our correlation id
    var buf: [READ_BUF_SIZE]u8 = undefined;
    var buf_len: usize = 0;

    while (true) {
        const n = readSome(fd, buf[buf_len..]) catch break;
        if (n == 0) {
            try writeStderr("daemon closed connection\n", .{});
            std.process.exit(1);
        }
        buf_len += n;

        var start: usize = 0;
        while (std.mem.indexOfScalar(u8, buf[start..buf_len], '\n')) |nl| {
            const line = buf[start .. start + nl];
            start += nl + 1;
            if (line.len == 0) continue;

            const parsed = Envelope.parse(allocator, line) catch continue;
            defer parsed.deinit();
            const msg = parsed.value;

            if (msg.id == null or !std.mem.eql(u8, msg.id.?, correlation_id)) continue;

            if (msg.type == .@"error") {
                const err_payload = std.json.parseFromValue(envelope_mod.ErrorPayload, allocator, msg.payload, .{}) catch {
                    try writeStderr("error from daemon\n", .{});
                    std.process.exit(1);
                };
                defer err_payload.deinit();
                try writeStderr("error: {s}\n", .{err_payload.value.message});
                std.process.exit(1);
            }

            if (msg.type == .reply) {
                try printPayload(allocator, msg.payload, json_mode);
                return;
            }
        }

        if (start > 0) shiftBuffer(&buf, &buf_len, start);
        if (buf_len == buf.len) {
            try writeStderr("response too large\n", .{});
            std.process.exit(1);
        }
    }

    try writeStderr("no reply received\n", .{});
    std.process.exit(1);
}

fn cmdGet(
    allocator: std.mem.Allocator,
    fd: posix.fd_t,
    channel: []const u8,
    json_mode: bool,
) !void {
    const sub_env = Envelope{ .type = .subscribe, .channel = channel };
    const bytes = try sub_env.stringify(allocator);
    defer allocator.free(bytes);
    try socketWriteLine(fd, bytes);

    var buf: [READ_BUF_SIZE]u8 = undefined;
    var buf_len: usize = 0;

    while (true) {
        const n = readSome(fd, buf[buf_len..]) catch break;
        if (n == 0) {
            try writeStderr("daemon closed connection without sending event\n", .{});
            std.process.exit(1);
        }
        buf_len += n;

        var start: usize = 0;
        while (std.mem.indexOfScalar(u8, buf[start..buf_len], '\n')) |nl| {
            const line = buf[start .. start + nl];
            start += nl + 1;
            if (line.len == 0) continue;

            const parsed = Envelope.parse(allocator, line) catch continue;
            defer parsed.deinit();
            const msg = parsed.value;

            if (msg.type == .@"error") {
                const err_payload = std.json.parseFromValue(envelope_mod.ErrorPayload, allocator, msg.payload, .{}) catch {
                    try writeStderr("error from daemon\n", .{});
                    std.process.exit(1);
                };
                defer err_payload.deinit();
                try writeStderr("error: {s}\n", .{err_payload.value.message});
                std.process.exit(1);
            }

            if (msg.type == .event) {
                try printPayload(allocator, msg.payload, json_mode);
                return;
            }
        }

        if (start > 0) shiftBuffer(&buf, &buf_len, start);
        if (buf_len == buf.len) {
            try writeStderr("event too large\n", .{});
            std.process.exit(1);
        }
    }

    try writeStderr("no event received\n", .{});
    std.process.exit(1);
}

fn cmdSubscribe(
    allocator: std.mem.Allocator,
    fd: posix.fd_t,
    channel: []const u8,
) !void {
    const sub_env = Envelope{ .type = .subscribe, .channel = channel };
    const bytes = try sub_env.stringify(allocator);
    defer allocator.free(bytes);
    try socketWriteLine(fd, bytes);

    var buf: [READ_BUF_SIZE]u8 = undefined;
    var buf_len: usize = 0;

    while (true) {
        const n = readSome(fd, buf[buf_len..]) catch |err| switch (err) {
            error.Interrupted => return, // SIGINT
            else => break,
        };
        if (n == 0) break; // connection closed

        buf_len += n;

        var start: usize = 0;
        while (std.mem.indexOfScalar(u8, buf[start..buf_len], '\n')) |nl| {
            const line = buf[start .. start + nl];
            start += nl + 1;
            if (line.len == 0) continue;

            const parsed = Envelope.parse(allocator, line) catch continue;
            defer parsed.deinit();
            const msg = parsed.value;

            if (msg.type == .@"error") {
                const err_payload = std.json.parseFromValue(envelope_mod.ErrorPayload, allocator, msg.payload, .{}) catch {
                    try writeStderr("error from daemon\n", .{});
                    std.process.exit(1);
                };
                defer err_payload.deinit();
                try writeStderr("error: {s}\n", .{err_payload.value.message});
                std.process.exit(1);
            }

            if (msg.type == .event) {
                // Always print one compact JSON line per event for pipe-friendly streaming
                try printCompactLine(allocator, msg.payload);
            }
        }

        if (start > 0) shiftBuffer(&buf, &buf_len, start);
        if (buf_len == buf.len) {
            try writeStderr("event too large, skipping\n", .{});
            buf_len = 0;
        }
    }
}

// --- low-level helpers ---

fn resolveSocketPath(
    allocator: std.mem.Allocator,
    override: ?[]const u8,
    environ: std.process.Environ,
) ![]const u8 {
    if (override) |p| return p;

    if (std.process.Environ.getPosix(environ, "ZIG_SHELL_SOCKET")) |p| {
        return allocator.dupe(u8, p);
    }

    if (std.process.Environ.getPosix(environ, "XDG_RUNTIME_DIR")) |xdg| {
        return std.fs.path.join(allocator, &.{ xdg, DEFAULT_SOCKET_SUBPATH });
    }

    return allocator.dupe(u8, DEFAULT_FALLBACK_SOCKET);
}

fn connectSocket(path: []const u8) !posix.fd_t {
    var addr: posix.sockaddr.un = .{ .path = .{0} ** 108 };
    if (path.len >= addr.path.len) return error.PathTooLong;
    @memcpy(addr.path[0..path.len], path);

    const rc_sock = posix.system.socket(
        posix.AF.UNIX,
        posix.SOCK.STREAM | posix.SOCK.CLOEXEC,
        0,
    );
    switch (posix.errno(rc_sock)) {
        .SUCCESS => {},
        else => |e| return posix.unexpectedErrno(e),
    }
    const fd: posix.fd_t = @intCast(rc_sock);
    errdefer std.Io.Threaded.closeFd(fd);

    const addr_len: posix.socklen_t = @intCast(
        @offsetOf(posix.sockaddr.un, "path") + path.len + 1,
    );
    while (true) {
        switch (posix.errno(posix.system.connect(fd, @ptrCast(&addr), addr_len))) {
            .SUCCESS => break,
            .INTR => continue,
            .NOENT, .CONNREFUSED => return error.ConnectionRefused,
            else => |e| return posix.unexpectedErrno(e),
        }
    }

    return fd;
}

fn socketWriteLine(fd: posix.fd_t, bytes: []const u8) !void {
    try writeAllFd(fd, bytes);
    try writeAllFd(fd, "\n");
}

fn writeAllFd(fd: posix.fd_t, data: []const u8) !void {
    var written: usize = 0;
    while (written < data.len) {
        const rc = posix.system.write(fd, data[written..].ptr, data.len - written);
        switch (posix.errno(rc)) {
            .SUCCESS => written += @intCast(rc),
            .INTR => {},
            .PIPE, .CONNRESET => return error.BrokenPipe,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

fn readSome(fd: posix.fd_t, buf: []u8) !usize {
    while (true) {
        const rc = posix.system.read(fd, buf.ptr, buf.len);
        switch (posix.errno(rc)) {
            .SUCCESS => return @intCast(rc),
            .INTR => return error.Interrupted,
            .AGAIN => continue,
            else => |e| return posix.unexpectedErrno(e),
        }
    }
}

fn shiftBuffer(buf: []u8, buf_len: *usize, start: usize) void {
    const remaining = buf_len.* - start;
    if (remaining > 0) std.mem.copyForwards(u8, buf, buf[start..buf_len.*]);
    buf_len.* = remaining;
}

fn printPayload(allocator: std.mem.Allocator, value: std.json.Value, json_mode: bool) !void {
    if (json_mode) {
        try printCompactLine(allocator, value);
    } else {
        try printPrettyLine(allocator, value);
    }
}

fn printCompactLine(allocator: std.mem.Allocator, value: std.json.Value) !void {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try Stringify.value(value, .{}, &out.writer);
    const slice = out.writer.buffered();
    try writeAllFd(posix.STDOUT_FILENO, slice);
    try writeAllFd(posix.STDOUT_FILENO, "\n");
}

fn printPrettyLine(allocator: std.mem.Allocator, value: std.json.Value) !void {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try Stringify.value(value, .{ .whitespace = .indent_2 }, &out.writer);
    const slice = out.writer.buffered();
    try writeAllFd(posix.STDOUT_FILENO, slice);
    try writeAllFd(posix.STDOUT_FILENO, "\n");
}

fn writeStderr(comptime fmt: []const u8, args: anytype) !void {
    var buf: [512]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, fmt, args) catch fmt;
    try writeAllFd(posix.STDERR_FILENO, msg);
}

fn die(comptime fmt: []const u8, args: anytype) !void {
    try writeStderr(fmt, args);
    std.process.exit(1);
}

fn printHelp() !void {
    const help =
        \\Usage: shell-ctl [--socket <path>] [--json] <subcommand> <channel> [args...]
        \\
        \\Subcommands:
        \\  dispatch <channel> [json-payload]  Send a command and print the reply
        \\  get <channel>                      Print the current value of a channel (one-shot)
        \\  subscribe <channel>                Stream events to stdout until interrupted
        \\
        \\Options:
        \\  --socket, -s <path>  Override socket path (default: $XDG_RUNTIME_DIR/zig-shell/ipc.sock)
        \\  --json,   -j         Compact JSON output (default: pretty-printed)
        \\  --help,   -h         Show this help
        \\
        \\Environment:
        \\  ZIG_SHELL_SOCKET     Override socket path (overridden by --socket)
        \\  XDG_RUNTIME_DIR      Used to locate the default socket
        \\
        \\Examples:
        \\  shell-ctl get hyprland.workspaces
        \\  shell-ctl subscribe hyprland.active_workspace
        \\  shell-ctl dispatch hyprland.switchWorkspace '{"id":3}'
        \\  shell-ctl --json subscribe audio.sink.default | jq '.volume'
        \\
    ;
    try writeAllFd(posix.STDOUT_FILENO, help);
}
