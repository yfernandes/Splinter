const std = @import("std");
const posix = std.posix;
const seam = @cImport({
    @cInclude("shell.h");
});
const broker_mod = @import("broker.zig");

const log = std.log.scoped(.socket_server);

const READ_BUF_SIZE = 65536;

extern "c" fn unlink(path: [*:0]const u8) c_int;
extern "c" fn mkdir(path: [*:0]const u8, mode: c_uint) c_int;

pub const Conn = struct {
    fd: posix.fd_t,
    source_id: u32,
    client_id_buf: [48]u8,
    client_id_len: usize,
    read_buf: [READ_BUF_SIZE]u8,
    read_len: usize,
    server: *SocketServer,

    pub fn clientId(self: *const Conn) []const u8 {
        return self.client_id_buf[0..self.client_id_len];
    }
};

/// Called by main.zig's drainIpcOutbound() to route outbound broker items to plugin sockets.
/// main.zig checks client_id prefix and calls this for plugin-addressed items.
pub const DrainFn = *const fn () void;

pub const SocketServer = struct {
    allocator: std.mem.Allocator,
    broker: *broker_mod.Broker,
    server_fd: posix.fd_t,
    server_source: u32,
    conns: std.ArrayList(*Conn),
    next_id: u32,
    socket_path: []const u8,
    drain_fn: DrainFn,

    pub fn start(
        allocator: std.mem.Allocator,
        broker: *broker_mod.Broker,
        socket_path: []const u8,
        drain_fn: DrainFn,
    ) !*SocketServer {
        // Create socket directory
        if (std.fs.path.dirname(socket_path)) |dir| {
            const dir_z = try allocator.dupeZ(u8, dir);
            defer allocator.free(dir_z);
            _ = mkdir(dir_z.ptr, 0o755);
        }

        // Remove stale socket
        const path_z = try allocator.dupeZ(u8, socket_path);
        defer allocator.free(path_z);
        _ = unlink(path_z.ptr);

        // Create Unix socket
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

        // Bind
        var addr: posix.sockaddr.un = .{ .path = .{0} ** 108 };
        if (socket_path.len >= addr.path.len) return error.PathTooLong;
        @memcpy(addr.path[0..socket_path.len], socket_path);
        const addr_len: posix.socklen_t = @intCast(
            @offsetOf(posix.sockaddr.un, "path") + socket_path.len + 1,
        );
        switch (posix.errno(posix.system.bind(fd, @ptrCast(&addr), addr_len))) {
            .SUCCESS => {},
            else => |e| return posix.unexpectedErrno(e),
        }
        switch (posix.errno(posix.system.listen(fd, 16))) {
            .SUCCESS => {},
            else => |e| return posix.unexpectedErrno(e),
        }

        const self = try allocator.create(SocketServer);
        errdefer allocator.destroy(self);
        const owned_path = try allocator.dupe(u8, socket_path);
        errdefer allocator.free(owned_path);

        self.* = .{
            .allocator = allocator,
            .broker = broker,
            .server_fd = fd,
            .server_source = 0,
            .conns = .empty,
            .next_id = 0,
            .socket_path = owned_path,
            .drain_fn = drain_fn,
        };

        self.server_source = seam.shell_fd_add(fd, onAccept, self);
        log.info("IPC socket listening at {s}", .{socket_path});
        return self;
    }

    pub fn stop(self: *SocketServer) void {
        if (self.server_source != 0) seam.shell_fd_remove(self.server_source);
        std.Io.Threaded.closeFd(self.server_fd);

        const path_z = self.allocator.dupeZ(u8, self.socket_path) catch null;
        if (path_z) |z| {
            _ = unlink(z.ptr);
            self.allocator.free(z);
        }

        for (self.conns.items) |conn| {
            if (conn.source_id != 0) seam.shell_fd_remove(conn.source_id);
            std.Io.Threaded.closeFd(conn.fd);
            self.allocator.destroy(conn);
        }
        self.conns.deinit(self.allocator);
        self.allocator.free(self.socket_path);
        self.allocator.destroy(self);
    }

    /// Write bytes + newline to the plugin connection identified by client_id.
    pub fn writeToClient(self: *SocketServer, client_id: []const u8, bytes: []const u8) void {
        for (self.conns.items) |conn| {
            if (!std.mem.eql(u8, conn.clientId(), client_id)) continue;
            writeAllFd(conn.fd, bytes) catch |err| {
                log.warn("write to {s} failed: {s}", .{ client_id, @errorName(err) });
                return;
            };
            writeAllFd(conn.fd, "\n") catch {};
            return;
        }
    }

    fn removeConn(self: *SocketServer, conn: *Conn) void {
        var i: usize = 0;
        while (i < self.conns.items.len) {
            if (self.conns.items[i] == conn) {
                _ = self.conns.orderedRemove(i);
                return;
            }
            i += 1;
        }
    }
};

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

fn onAccept(fd: c_int, user_data: ?*anyopaque) callconv(.c) c_int {
    const server: *SocketServer = @ptrCast(@alignCast(user_data));

    var client_addr: posix.sockaddr.un = .{ .path = .{0} ** 108 };
    var client_addr_len: posix.socklen_t = @sizeOf(posix.sockaddr.un);
    const rc = posix.system.accept(fd, @ptrCast(&client_addr), &client_addr_len);
    const client_fd: posix.fd_t = switch (posix.errno(rc)) {
        .SUCCESS => @intCast(rc),
        .INTR, .AGAIN => return 1,
        else => |e| {
            log.warn("accept failed: {s}", .{@tagName(e)});
            return 1;
        },
    };

    const conn = server.allocator.create(Conn) catch {
        std.Io.Threaded.closeFd(client_fd);
        log.warn("OOM allocating connection", .{});
        return 1;
    };

    const id = server.next_id;
    server.next_id += 1;

    conn.* = .{
        .fd = client_fd,
        .source_id = 0,
        .client_id_buf = undefined,
        .client_id_len = 0,
        .read_buf = undefined,
        .read_len = 0,
        .server = server,
    };

    const id_str = std.fmt.bufPrint(&conn.client_id_buf, "plugin:{d}", .{id}) catch "plugin:?";
    conn.client_id_len = id_str.len;

    server.conns.append(server.allocator, conn) catch {
        server.allocator.destroy(conn);
        std.Io.Threaded.closeFd(client_fd);
        log.warn("OOM tracking connection", .{});
        return 1;
    };

    conn.source_id = seam.shell_fd_add(client_fd, onClientData, conn);
    log.info("plugin client connected: {s}", .{conn.clientId()});
    return 1; // G_SOURCE_CONTINUE
}

fn onClientData(fd: c_int, user_data: ?*anyopaque) callconv(.c) c_int {
    const conn: *Conn = @ptrCast(@alignCast(user_data));
    const server = conn.server;

    const space = conn.read_buf[conn.read_len..];
    if (space.len == 0) {
        log.warn("{s}: read buffer full, closing", .{conn.clientId()});
        disconnectConn(conn);
        return 0;
    }

    const n_raw = posix.system.read(fd, space.ptr, space.len);
    const n: isize = @bitCast(n_raw);
    if (n <= 0) {
        if (n < 0) {
            const err = posix.errno(n_raw);
            if (err == .INTR or err == .AGAIN) return 1;
            log.warn("{s}: read error: {s}", .{ conn.clientId(), @tagName(err) });
        } else {
            log.info("{s}: disconnected", .{conn.clientId()});
        }
        disconnectConn(conn);
        return 0;
    }
    conn.read_len += @intCast(n);

    // Process complete newline-delimited JSON lines
    var start: usize = 0;
    while (std.mem.indexOfScalar(u8, conn.read_buf[start..conn.read_len], '\n')) |nl_off| {
        const line = conn.read_buf[start .. start + nl_off];
        start += nl_off + 1;
        if (line.len == 0) continue;

        const parsed = broker_mod.Envelope.parse(server.allocator, line) catch |err| {
            log.warn("{s}: bad envelope: {s}", .{ conn.clientId(), @errorName(err) });
            continue;
        };
        defer parsed.deinit();

        server.broker.handle(conn.clientId(), parsed.value) catch |err| {
            log.warn("{s}: broker handle error: {s}", .{ conn.clientId(), @errorName(err) });
        };

        // Drain all outbound items (routes plugin items to us, webkit items to webview)
        server.drain_fn();
    }

    // Shift remaining partial data to front of buffer
    if (start > 0) {
        const remaining = conn.read_len - start;
        if (remaining > 0) {
            std.mem.copyForwards(u8, &conn.read_buf, conn.read_buf[start..conn.read_len]);
        }
        conn.read_len = remaining;
    }

    return 1; // G_SOURCE_CONTINUE
}

fn disconnectConn(conn: *Conn) void {
    const server = conn.server;
    log.info("{s}: cleaning up", .{conn.clientId()});
    server.broker.onPluginDisconnected(conn.clientId());
    if (conn.source_id != 0) seam.shell_fd_remove(conn.source_id);
    std.Io.Threaded.closeFd(conn.fd);
    server.removeConn(conn);
    server.allocator.destroy(conn);
}
