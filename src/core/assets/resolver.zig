const std = @import("std");

// MIME type from file extension. Returns a static string literal.
fn mimeType(path: []const u8) [*:0]const u8 {
    const ext = std.fs.path.extension(path);
    if (std.mem.eql(u8, ext, ".html") or std.mem.eql(u8, ext, ".htm")) return "text/html; charset=utf-8";
    if (std.mem.eql(u8, ext, ".css")) return "text/css; charset=utf-8";
    if (std.mem.eql(u8, ext, ".js") or std.mem.eql(u8, ext, ".mjs")) return "text/javascript";
    if (std.mem.eql(u8, ext, ".json")) return "application/json";
    if (std.mem.eql(u8, ext, ".png")) return "image/png";
    if (std.mem.eql(u8, ext, ".svg")) return "image/svg+xml";
    if (std.mem.eql(u8, ext, ".ico")) return "image/x-icon";
    if (std.mem.eql(u8, ext, ".woff2")) return "font/woff2";
    if (std.mem.eql(u8, ext, ".woff")) return "font/woff";
    if (std.mem.eql(u8, ext, ".ttf")) return "font/ttf";
    return "application/octet-stream";
}

// Free a buffer previously returned by zig_shell_resolve_asset.
// C must call this instead of free() since the buffer is page_allocator-owned.
export fn zig_shell_free_asset(ptr: [*]u8, len: usize) void {
    std.heap.page_allocator.free(ptr[0..len]);
}

// Called by the C-side app:// URI scheme handler.
// Returns 0 on success; *out_bytes is page_allocator-owned — caller must call
// zig_shell_free_asset(ptr, len) when done, NOT libc free().
// Returns non-zero on any error (not found, path traversal, I/O error).
export fn zig_shell_resolve_asset(
    bundle_root: [*:0]const u8,
    uri_path: [*:0]const u8,
    out_bytes: *[*]u8,
    out_len: *usize,
    out_mime: *[*:0]const u8,
) c_int {
    resolve(bundle_root, uri_path, out_bytes, out_len, out_mime) catch return -1;
    return 0;
}

fn resolve(
    bundle_root_z: [*:0]const u8,
    uri_path_z: [*:0]const u8,
    out_bytes: *[*]u8,
    out_len: *usize,
    out_mime: *[*:0]const u8,
) !void {
    const alloc = std.heap.page_allocator;
    const root = std.mem.span(bundle_root_z);
    var path = std.mem.span(uri_path_z);

    // Strip leading slashes; default empty path to index.html.
    while (path.len > 0 and path[0] == '/') path = path[1..];
    if (path.len == 0) path = "index.html";

    // Reject path traversal: no segment may be "..".
    var seg_it = std.mem.splitScalar(u8, path, '/');
    while (seg_it.next()) |seg| {
        if (std.mem.eql(u8, seg, "..")) return error.PathTraversal;
    }

    var fallback_path: ?[]u8 = null;
    defer if (fallback_path) |p| alloc.free(p);

    var full = try std.fs.path.join(alloc, &.{ root, path });
    defer alloc.free(full);

    const fd = std.posix.openat(std.posix.AT.FDCWD, full, .{ .ACCMODE = .RDONLY }, 0) catch |err| switch (err) {
        error.FileNotFound => blk: {
            if (std.fs.path.extension(path).len != 0) return err;
            alloc.free(full);
            const fallback_full = try std.fs.path.join(alloc, &.{ root, "200.html" });
            full = fallback_full;
            fallback_path = try alloc.dupe(u8, "200.html");
            break :blk try std.posix.openat(std.posix.AT.FDCWD, full, .{ .ACCMODE = .RDONLY }, 0);
        },
        else => return err,
    };
    defer std.Io.Threaded.closeFd(fd);

    var list: std.ArrayList(u8) = .empty;
    errdefer list.deinit(alloc);

    var buf: [4096]u8 = undefined;
    while (true) {
        const n = try std.posix.read(fd, &buf);
        if (n == 0) break;
        if (list.items.len + n > 50 * 1024 * 1024) return error.FileTooLarge;
        try list.appendSlice(alloc, buf[0..n]);
    }

    const bytes = try list.toOwnedSlice(alloc);
    out_bytes.* = bytes.ptr;
    out_len.* = bytes.len;
    out_mime.* = mimeType(fallback_path orelse path);
}

test "mimeType extension lookup" {
    const t = std.testing;
    try t.expectEqualStrings("text/html; charset=utf-8", std.mem.span(mimeType("index.html")));
    try t.expectEqualStrings("text/javascript", std.mem.span(mimeType("app.js")));
    try t.expectEqualStrings("text/javascript", std.mem.span(mimeType("mod.mjs")));
    try t.expectEqualStrings("text/css; charset=utf-8", std.mem.span(mimeType("style.css")));
    try t.expectEqualStrings("image/png", std.mem.span(mimeType("icon.png")));
    try t.expectEqualStrings("application/octet-stream", std.mem.span(mimeType("data.bin")));
}

test "extensionless SPA path falls back to 200.html" {
    const alloc = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const io = std.testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "200.html", .data = "<!doctype html>spa" });

    const root = try std.fs.path.join(alloc, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer alloc.free(root);
    const root_z = try alloc.dupeZ(u8, root);
    defer alloc.free(root_z);
    const path_z = try alloc.dupeZ(u8, "/bartest");
    defer alloc.free(path_z);

    var bytes: [*]u8 = undefined;
    var len: usize = 0;
    var mime: [*:0]const u8 = undefined;
    defer zig_shell_free_asset(bytes, len);

    try resolve(root_z.ptr, path_z.ptr, &bytes, &len, &mime);

    try std.testing.expectEqualStrings("<!doctype html>spa", bytes[0..len]);
    try std.testing.expectEqualStrings("text/html; charset=utf-8", std.mem.span(mime));
}
