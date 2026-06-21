const std = @import("std");
const types = @import("types.zig");

pub const ParseError = error{MissingDelimiter};

/// Split a socket2 line on ">>>". Strips trailing \r\n.
/// Returned slices borrow from `line`.
pub fn splitLine(line: []const u8) ParseError!struct { name: []const u8, data: []const u8 } {
    var end = line.len;
    while (end > 0 and (line[end - 1] == '\n' or line[end - 1] == '\r')) end -= 1;
    const stripped = line[0..end];
    const delim = std.mem.indexOf(u8, stripped, ">>>") orelse return error.MissingDelimiter;
    return .{ .name = stripped[0..delim], .data = stripped[delim + 3 ..] };
}

/// Split `data` into exactly `max_fields` fields by comma.
/// The last field absorbs everything remaining, including any commas.
/// All returned slices borrow from `data`.
pub fn splitArgs(data: []const u8, comptime max_fields: usize) [max_fields][]const u8 {
    var result: [max_fields][]const u8 = .{""} ** max_fields;
    var rest = data;
    inline for (0..max_fields - 1) |i| {
        if (std.mem.indexOfScalar(u8, rest, ',')) |comma| {
            result[i] = rest[0..comma];
            rest = rest[comma + 1 ..];
        } else {
            result[i] = rest;
            rest = "";
        }
    }
    result[max_fields - 1] = rest;
    return result;
}

/// Parse a raw socket2 line into a typed Event.
/// Slices in the returned Event borrow from `line`.
pub fn parseLine(line: []const u8) ParseError!types.Event {
    const parts = try splitLine(line);
    const name = parts.name;
    const data = parts.data;

    if (std.mem.eql(u8, name, "workspace")) {
        return .{ .workspace = .{ .name = data } };
    } else if (std.mem.eql(u8, name, "focusedmon")) {
        const args = splitArgs(data, 2);
        return .{ .focused_mon = .{ .monitor = args[0], .workspace = args[1] } };
    } else if (std.mem.eql(u8, name, "activewindow")) {
        const args = splitArgs(data, 2);
        return .{ .active_window = .{ .class = args[0], .title = args[1] } };
    } else if (std.mem.eql(u8, name, "openwindow")) {
        const args = splitArgs(data, 4);
        return .{ .open_window = .{
            .address = args[0],
            .workspace = args[1],
            .class = args[2],
            .title = args[3],
        } };
    } else if (std.mem.eql(u8, name, "closewindow")) {
        return .{ .close_window = .{ .address = data } };
    } else if (std.mem.eql(u8, name, "createworkspace")) {
        return .{ .create_workspace = .{ .name = data } };
    } else if (std.mem.eql(u8, name, "destroyworkspace")) {
        return .{ .destroy_workspace = .{ .name = data } };
    } else if (std.mem.eql(u8, name, "monitoradded")) {
        return .{ .monitor_added = .{ .name = data } };
    } else if (std.mem.eql(u8, name, "monitorremoved")) {
        return .{ .monitor_removed = .{ .name = data } };
    }

    return .unknown;
}

test "splitLine splits on >>> and strips trailing newline" {
    const result = try splitLine("workspace>>>1\n");
    try std.testing.expectEqualStrings("workspace", result.name);
    try std.testing.expectEqualStrings("1", result.data);
}

test "splitLine strips CRLF line endings" {
    const result = try splitLine("workspace>>>main\r\n");
    try std.testing.expectEqualStrings("main", result.data);
}

test "splitLine returns error on missing delimiter" {
    try std.testing.expectError(error.MissingDelimiter, splitLine("invalid line\n"));
}

test "splitArgs last field absorbs commas" {
    const args = splitArgs("abc123,main,kitty,tmux: my session, here", 4);
    try std.testing.expectEqualStrings("abc123", args[0]);
    try std.testing.expectEqualStrings("main", args[1]);
    try std.testing.expectEqualStrings("kitty", args[2]);
    try std.testing.expectEqualStrings("tmux: my session, here", args[3]);
}

test "splitArgs pads with empty strings when data has fewer fields than max" {
    const args = splitArgs("a,b", 4);
    try std.testing.expectEqualStrings("a", args[0]);
    try std.testing.expectEqualStrings("b", args[1]);
    try std.testing.expectEqualStrings("", args[2]);
    try std.testing.expectEqualStrings("", args[3]);
}

test "parseLine workspace" {
    const event = try parseLine("workspace>>>2\n");
    try std.testing.expectEqualStrings("2", event.workspace.name);
}

test "parseLine focusedmon" {
    const event = try parseLine("focusedmon>>>DP-1,2\n");
    try std.testing.expectEqualStrings("DP-1", event.focused_mon.monitor);
    try std.testing.expectEqualStrings("2", event.focused_mon.workspace);
}

test "parseLine activewindow with comma in title" {
    const event = try parseLine("activewindow>>>kitty,tmux: session, notes\n");
    try std.testing.expectEqualStrings("kitty", event.active_window.class);
    try std.testing.expectEqualStrings("tmux: session, notes", event.active_window.title);
}

test "parseLine openwindow with comma-containing title" {
    const event = try parseLine("openwindow>>>0xdeadbeef,main,firefox,GitHub: Issues, PRs\n");
    try std.testing.expectEqualStrings("0xdeadbeef", event.open_window.address);
    try std.testing.expectEqualStrings("main", event.open_window.workspace);
    try std.testing.expectEqualStrings("firefox", event.open_window.class);
    try std.testing.expectEqualStrings("GitHub: Issues, PRs", event.open_window.title);
}

test "parseLine closewindow" {
    const event = try parseLine("closewindow>>>0xdeadbeef\n");
    try std.testing.expectEqualStrings("0xdeadbeef", event.close_window.address);
}

test "parseLine createworkspace and destroyworkspace" {
    const create = try parseLine("createworkspace>>>3\n");
    try std.testing.expectEqualStrings("3", create.create_workspace.name);

    const destroy = try parseLine("destroyworkspace>>>3\n");
    try std.testing.expectEqualStrings("3", destroy.destroy_workspace.name);
}

test "parseLine monitoradded and monitorremoved" {
    const added = try parseLine("monitoradded>>>HDMI-A-1\n");
    try std.testing.expectEqualStrings("HDMI-A-1", added.monitor_added.name);

    const removed = try parseLine("monitorremoved>>>HDMI-A-1\n");
    try std.testing.expectEqualStrings("HDMI-A-1", removed.monitor_removed.name);
}

test "parseLine unknown events return .unknown" {
    const event = try parseLine("someunknownevent>>>data\n");
    try std.testing.expectEqualStrings("unknown", @tagName(event));
}
