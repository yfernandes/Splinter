// Bundle file-change watcher for dev mode. Watches the bundle root (and its
// sub-directories) with inotify and schedules a WebView reload via the C seam
// when a file change is detected. Multiple rapid changes are coalesced into a
// single reload (300 ms debounce).
//
// Enabled at runtime when the ZIG_SHELL_DEV environment variable is set.
// Meant for shell-author iteration — not compiled out in release, but never
// started unless the env var is present.

const std = @import("std");
const linux = std.os.linux;
const posix = std.posix;
const seam = @cImport({
    @cInclude("shell.h");
});

const log = std.log.scoped(.dev);

const WATCH_MASK: u32 = linux.IN.CLOSE_WRITE | linux.IN.MOVED_TO |
    linux.IN.CREATE | linux.IN.MODIFY;
const DEBOUNCE_MS: i64 = 300;
const POLL_MS: i32 = 100;

const WdMap = std.AutoHashMap(i32, []const u8);

const Ctx = struct {
    ifd: posix.fd_t,
    running: std.atomic.Value(bool),
    bundle_root: []const u8,
    alloc: std.mem.Allocator,
    wd_map: WdMap,

    fn addWatch(self: *Ctx, abs_path: []const u8) void {
        const path_z = self.alloc.dupeZ(u8, abs_path) catch return;
        defer self.alloc.free(path_z);

        const rc = linux.inotify_add_watch(self.ifd, path_z.ptr, WATCH_MASK);
        if (posix.errno(rc) != .SUCCESS) {
            log.warn("inotify_add_watch({s}): {}", .{ abs_path, posix.errno(rc) });
            return;
        }
        const wd: i32 = @intCast(rc);

        const owned = self.alloc.dupe(u8, abs_path) catch return;
        self.wd_map.put(wd, owned) catch self.alloc.free(owned);
    }

    // Recursively adds inotify watches for abs_path and all subdirectories.
    fn addWatchRecursive(self: *Ctx, abs_path: []const u8) void {
        self.addWatch(abs_path);

        const path_z = self.alloc.dupeZ(u8, abs_path) catch return;
        defer self.alloc.free(path_z);

        const dir_fd = posix.openat(
            posix.AT.FDCWD,
            path_z,
            .{ .ACCMODE = .RDONLY, .DIRECTORY = true },
            0,
        ) catch return;
        defer std.Io.Threaded.closeFd(dir_fd);

        var buf: [4096]u8 align(@alignOf(linux.dirent64)) = undefined;
        while (true) {
            const rc = linux.getdents64(@intCast(dir_fd), &buf, buf.len);
            if (posix.errno(rc) != .SUCCESS or rc == 0) break;

            var off: usize = 0;
            while (off < rc) {
                const entry: *const linux.dirent64 =
                    @ptrCast(@alignCast(buf[off..].ptr));
                const name_ptr: [*:0]const u8 =
                    @ptrCast(buf[off + @offsetOf(linux.dirent64, "name") ..].ptr);
                const name = std.mem.span(name_ptr);

                if (entry.type == linux.DT.DIR and
                    !std.mem.eql(u8, name, ".") and
                    !std.mem.eql(u8, name, ".."))
                {
                    const child = std.fs.path.join(
                        self.alloc,
                        &.{ abs_path, name },
                    ) catch {
                        off += entry.reclen;
                        continue;
                    };
                    defer self.alloc.free(child);
                    self.addWatchRecursive(child);
                }

                off += entry.reclen;
            }
        }
    }
};

fn watcherThread(ctx: *Ctx) void {
    log.info("watching bundle: {s}", .{ctx.bundle_root});
    ctx.addWatchRecursive(ctx.bundle_root);

    var poll_fds = [_]posix.pollfd{
        .{ .fd = ctx.ifd, .events = posix.POLL.IN, .revents = 0 },
    };
    var buf: [4096]u8 align(@alignOf(linux.inotify_event)) = undefined;
    var last_event: i64 = 0;

    while (ctx.running.load(.acquire)) {
        _ = posix.poll(&poll_fds, POLL_MS) catch break;

        if (last_event != 0) {
            const elapsed = monotonicMillis() - last_event;
            if (elapsed >= DEBOUNCE_MS) {
                log.debug("bundle changed — scheduling reload", .{});
                seam.shell_schedule_reload();
                last_event = 0;
            }
        }

        if (poll_fds[0].revents & posix.POLL.IN == 0) continue;

        const n = posix.read(ctx.ifd, &buf) catch break;

        var off: usize = 0;
        while (off + @sizeOf(linux.inotify_event) <= n) {
            const ev: *const linux.inotify_event =
                @ptrCast(@alignCast(buf[off..].ptr));
            const event_sz = @sizeOf(linux.inotify_event) + ev.len;

            if (ev.mask & linux.IN.Q_OVERFLOW != 0) {
                // Missed events: reload to be safe.
                last_event = monotonicMillis();
            } else if (ev.mask & linux.IN.ISDIR != 0 and
                ev.mask & linux.IN.CREATE != 0)
            {
                // New subdirectory — start watching it.
                if (ev.getName()) |name| {
                    if (ctx.wd_map.get(ev.wd)) |parent| {
                        const child = std.fs.path.join(
                            ctx.alloc,
                            &.{ parent, name },
                        ) catch {
                            off += event_sz;
                            continue;
                        };
                        defer ctx.alloc.free(child);
                        ctx.addWatchRecursive(child);
                    }
                }
            } else if (ev.mask & (linux.IN.CLOSE_WRITE | linux.IN.MOVED_TO |
                linux.IN.MODIFY | linux.IN.CREATE) != 0 and
                ev.mask & linux.IN.ISDIR == 0)
            {
                last_event = monotonicMillis();
            }

            off += event_sz;
        }
    }
}

fn monotonicMillis() i64 {
    var ts: linux.timespec = undefined;
    switch (linux.errno(linux.clock_gettime(.MONOTONIC, &ts))) {
        .SUCCESS => return @as(i64, @intCast(ts.sec)) * 1000 + @divTrunc(@as(i64, @intCast(ts.nsec)), 1_000_000),
        else => return 0,
    }
}

pub const Watcher = struct {
    ctx: *Ctx,
    thread: std.Thread,

    pub fn start(alloc: std.mem.Allocator, bundle_root: []const u8) !Watcher {
        const ifd_rc = linux.inotify_init1(linux.IN.CLOEXEC);
        if (posix.errno(ifd_rc) != .SUCCESS)
            return error.InotifyInitFailed;
        const ifd: posix.fd_t = @intCast(ifd_rc);
        errdefer std.Io.Threaded.closeFd(ifd);

        const ctx = try alloc.create(Ctx);
        errdefer alloc.destroy(ctx);

        ctx.* = .{
            .ifd = ifd,
            .running = .init(true),
            .bundle_root = try alloc.dupe(u8, bundle_root),
            .alloc = alloc,
            .wd_map = WdMap.init(alloc),
        };
        errdefer {
            alloc.free(ctx.bundle_root);
            ctx.wd_map.deinit();
        }

        const thread = try std.Thread.spawn(.{}, watcherThread, .{ctx});
        return .{ .ctx = ctx, .thread = thread };
    }

    pub fn stop(self: *Watcher) void {
        self.ctx.running.store(false, .release);
        self.thread.join();

        std.Io.Threaded.closeFd(self.ctx.ifd);
        self.ctx.alloc.free(self.ctx.bundle_root);

        var val_it = self.ctx.wd_map.valueIterator();
        while (val_it.next()) |v| self.ctx.alloc.free(v.*);
        self.ctx.wd_map.deinit();

        self.ctx.alloc.destroy(self.ctx);
    }
};
