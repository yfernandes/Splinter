const std = @import("std");
const linux = std.os.linux;
const posix = std.posix;

pub const DeviceKind = enum {
    screen,
    keyboard,
};

pub const Device = struct {
    kind: DeviceKind,
    name: []const u8,
    path: []const u8,
};

pub const Reading = struct {
    value: f64,
    raw: u32,
    max: u32,
    device: []const u8,
};

pub const Options = struct {
    screen_device: ?[]const u8 = null,
    keyboard_device: ?[]const u8 = null,
};

pub const Error = error{
    NoDevice,
    InvalidBrightness,
    PermissionDenied,
    AccessDenied,
    FileNotFound,
    OutOfMemory,
    PathTooLong,
    Unexpected,
};

const READ_LIMIT = 64;

pub fn discover(allocator: std.mem.Allocator, root: []const u8, options: Options) ![]Device {
    var devices: std.ArrayList(Device) = .empty;
    errdefer deinitDevices(allocator, devices.items);

    try discoverKind(allocator, &devices, root, "backlight", .screen, options.screen_device);
    try discoverKind(allocator, &devices, root, "leds", .keyboard, options.keyboard_device);

    return devices.toOwnedSlice(allocator);
}

pub fn deinitDevices(allocator: std.mem.Allocator, devices: []Device) void {
    for (devices) |dev| {
        allocator.free(dev.name);
        allocator.free(dev.path);
    }
    allocator.free(devices);
}

pub fn readDevice(allocator: std.mem.Allocator, device: Device) !Reading {
    const raw = try readUintAt(allocator, device.path, "brightness");
    const max = try readUintAt(allocator, device.path, "max_brightness");
    return makeReading(device.name, raw, max);
}

pub fn writeNormalized(allocator: std.mem.Allocator, device: Device, value: f64) !Reading {
    const max = try readUintAt(allocator, device.path, "max_brightness");
    const raw = normalizedToRaw(value, max);
    try writeUintAt(allocator, device.path, "brightness", raw);
    return makeReading(device.name, raw, max);
}

pub fn parseUint(bytes: []const u8) !u32 {
    const trimmed = std.mem.trim(u8, bytes, " \t\r\n");
    if (trimmed.len == 0) return error.InvalidBrightness;
    return std.fmt.parseUnsigned(u32, trimmed, 10) catch error.InvalidBrightness;
}

pub fn normalized(raw: u32, max: u32) !f64 {
    if (max == 0 or raw > max) return error.InvalidBrightness;
    return @as(f64, @floatFromInt(raw)) / @as(f64, @floatFromInt(max));
}

pub fn normalizedToRaw(value: f64, max: u32) u32 {
    if (max == 0) return 0;
    const clamped = std.math.clamp(value, 0.0, 1.0);
    const scaled = @round(clamped * @as(f64, @floatFromInt(max)));
    return @intFromFloat(scaled);
}

fn discoverKind(
    allocator: std.mem.Allocator,
    devices: *std.ArrayList(Device),
    root: []const u8,
    class_name: []const u8,
    kind: DeviceKind,
    configured: ?[]const u8,
) !void {
    const class_path = try std.fs.path.join(allocator, &.{ root, class_name });
    defer allocator.free(class_path);

    const fd = openDir(allocator, class_path) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer std.Io.Threaded.closeFd(fd);

    var names: std.ArrayList([]const u8) = .empty;
    defer {
        for (names.items) |name| allocator.free(name);
        names.deinit(allocator);
    }

    try readEntryNames(allocator, fd, &names, kind);
    std.mem.sort([]const u8, names.items, {}, stringLessThan);

    for (names.items) |name| {
        if (configured) |want| {
            if (!std.mem.eql(u8, want, name)) continue;
        }

        const path = try std.fs.path.join(allocator, &.{ class_path, name });
        errdefer allocator.free(path);
        const owned_name = try allocator.dupe(u8, name);
        errdefer allocator.free(owned_name);

        try devices.append(allocator, .{
            .kind = kind,
            .name = owned_name,
            .path = path,
        });

        if (configured == null) break;
    }
}

fn readEntryNames(
    allocator: std.mem.Allocator,
    fd: posix.fd_t,
    names: *std.ArrayList([]const u8),
    kind: DeviceKind,
) !void {
    var buf: [4096]u8 align(@alignOf(linux.dirent64)) = undefined;
    while (true) {
        const rc = linux.getdents64(@intCast(fd), &buf, buf.len);
        if (posix.errno(rc) != .SUCCESS) return error.Unexpected;
        if (rc == 0) break;

        var off: usize = 0;
        while (off < rc) {
            const entry: *const linux.dirent64 = @ptrCast(@alignCast(buf[off..].ptr));
            const name_ptr: [*:0]const u8 = @ptrCast(buf[off + @offsetOf(linux.dirent64, "name") ..].ptr);
            const name = std.mem.span(name_ptr);
            defer off += entry.reclen;

            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            if (kind == .keyboard and std.mem.indexOf(u8, name, "kbd_backlight") == null) continue;
            try names.append(allocator, try allocator.dupe(u8, name));
        }
    }
}

fn makeReading(device: []const u8, raw: u32, max: u32) !Reading {
    return .{
        .value = try normalized(raw, max),
        .raw = raw,
        .max = max,
        .device = device,
    };
}

fn readUintAt(allocator: std.mem.Allocator, dir_path: []const u8, file_name: []const u8) !u32 {
    const path = try std.fs.path.join(allocator, &.{ dir_path, file_name });
    defer allocator.free(path);

    const fd = try openFile(allocator, path, .read);
    defer std.Io.Threaded.closeFd(fd);

    var buf: [READ_LIMIT]u8 = undefined;
    const n = try posix.read(fd, &buf);
    return parseUint(buf[0..n]);
}

fn writeUintAt(allocator: std.mem.Allocator, dir_path: []const u8, file_name: []const u8, value: u32) !void {
    const path = try std.fs.path.join(allocator, &.{ dir_path, file_name });
    defer allocator.free(path);

    const fd = try openFile(allocator, path, .write);
    defer std.Io.Threaded.closeFd(fd);

    var buf: [32]u8 = undefined;
    const text = try std.fmt.bufPrint(&buf, "{d}\n", .{value});
    try writeAll(fd, text);
}

const FileMode = enum { read, write };

fn openFile(allocator: std.mem.Allocator, path: []const u8, mode: FileMode) !posix.fd_t {
    const path_z = try allocator.dupeZ(u8, path);
    defer allocator.free(path_z);

    const flags: posix.O = switch (mode) {
        .read => .{ .ACCMODE = .RDONLY, .CLOEXEC = true },
        .write => .{ .ACCMODE = .WRONLY, .CLOEXEC = true },
    };
    return posix.openat(posix.AT.FDCWD, path_z, flags, 0) catch |err| mapOpenError(err);
}

fn openDir(allocator: std.mem.Allocator, path: []const u8) !posix.fd_t {
    const path_z = try allocator.dupeZ(u8, path);
    defer allocator.free(path_z);
    return posix.openat(posix.AT.FDCWD, path_z, .{
        .ACCMODE = .RDONLY,
        .DIRECTORY = true,
        .CLOEXEC = true,
    }, 0) catch |err| mapOpenError(err);
}

fn mapOpenError(err: anyerror) Error {
    return switch (err) {
        error.FileNotFound => error.FileNotFound,
        error.AccessDenied => error.AccessDenied,
        error.PermissionDenied => error.PermissionDenied,
        error.OutOfMemory => error.OutOfMemory,
        error.NameTooLong => error.PathTooLong,
        else => error.Unexpected,
    };
}

fn writeAll(fd: posix.fd_t, data: []const u8) !void {
    var written: usize = 0;
    while (written < data.len) {
        const rc = posix.system.write(fd, data[written..].ptr, data.len - written);
        switch (posix.errno(rc)) {
            .SUCCESS => written += @intCast(rc),
            .INTR => {},
            .ACCES, .PERM => return error.PermissionDenied,
            else => return error.Unexpected,
        }
    }
}

fn stringLessThan(_: void, lhs: []const u8, rhs: []const u8) bool {
    return std.mem.lessThan(u8, lhs, rhs);
}

test "parseUint accepts sysfs-style whitespace" {
    try std.testing.expectEqual(@as(u32, 42), try parseUint("42\n"));
    try std.testing.expectEqual(@as(u32, 7), try parseUint(" 7 \t\n"));
    try std.testing.expectError(error.InvalidBrightness, parseUint("\n"));
    try std.testing.expectError(error.InvalidBrightness, parseUint("nope\n"));
}

test "normalization clamps writes and rejects invalid reads" {
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), try normalized(50, 100), 0.0001);
    try std.testing.expectError(error.InvalidBrightness, normalized(1, 0));
    try std.testing.expectError(error.InvalidBrightness, normalized(11, 10));

    try std.testing.expectEqual(@as(u32, 0), normalizedToRaw(-1.0, 100));
    try std.testing.expectEqual(@as(u32, 38), normalizedToRaw(0.375, 100));
    try std.testing.expectEqual(@as(u32, 100), normalizedToRaw(2.0, 100));
}

test "discover finds screen and keyboard devices under a sysfs-shaped root" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const io = std.testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "placeholder", .data = "" });
    try tmp.dir.createDirPath(io, "backlight/intel_backlight");
    try tmp.dir.writeFile(io, .{ .sub_path = "backlight/intel_backlight/brightness", .data = "40\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "backlight/intel_backlight/max_brightness", .data = "100\n" });
    try tmp.dir.createDirPath(io, "leds/asus::kbd_backlight");
    try tmp.dir.writeFile(io, .{ .sub_path = "leds/asus::kbd_backlight/brightness", .data = "1\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "leds/asus::kbd_backlight/max_brightness", .data = "3\n" });
    try tmp.dir.createDirPath(io, "leds/input3::capslock");

    const root = try std.fs.path.join(std.testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer std.testing.allocator.free(root);

    const devices = try discover(std.testing.allocator, root, .{});
    defer deinitDevices(std.testing.allocator, devices);

    try std.testing.expectEqual(@as(usize, 2), devices.len);
    try std.testing.expectEqual(DeviceKind.screen, devices[0].kind);
    try std.testing.expectEqualStrings("intel_backlight", devices[0].name);
    try std.testing.expectEqual(DeviceKind.keyboard, devices[1].kind);
    try std.testing.expectEqualStrings("asus::kbd_backlight", devices[1].name);

    const screen = try readDevice(std.testing.allocator, devices[0]);
    try std.testing.expectApproxEqAbs(@as(f64, 0.4), screen.value, 0.0001);
    try std.testing.expectEqual(@as(u32, 40), screen.raw);
    try std.testing.expectEqual(@as(u32, 100), screen.max);
}
