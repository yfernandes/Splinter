//! Pure greetd IPC codec — no I/O, no OS calls.
//!
//! Wire format: 4-byte LE u32 length + JSON payload.
//!
//! Requests:
//!   { "type": "create_session", "username": "..." }
//!   { "type": "post_auth_message_response", "response": "..." | null }
//!   { "type": "start_session", "cmd": [...], "env": [...] }
//!   { "type": "cancel_session" }
//!
//! Responses:
//!   { "type": "auth_message", "auth_message_type": "Secret"|"Visible"|"Info"|"Error", "auth_message": "..." }
//!   { "type": "success" }
//!   { "type": "error", "error_type": "AuthError"|"Error", "description": "..." }

const std = @import("std");

pub const MAX_FRAME_SIZE: u32 = 1 * 1024 * 1024;

pub const Request = union(enum) {
    create_session: struct { username: []const u8 },
    post_auth_message_response: struct { response: ?[]const u8 },
    start_session: struct { cmd: []const []const u8, env: []const []const u8 },
    cancel_session: void,
};

pub const Response = union(enum) {
    auth_message: struct { auth_message_type: []u8, auth_message: []u8 },
    success: void,
    @"error": struct { error_type: []u8, description: []u8 },
    unknown: []u8,
};

pub const DecodeError = error{ TooShort, FrameTooLarge, InvalidJson, InvalidResponse, OutOfMemory };

/// Read the 4-byte LE frame length prefix from buf. Errors if buf < 4 bytes or
/// the declared length exceeds MAX_FRAME_SIZE.
pub fn readFrameLength(buf: []const u8) DecodeError!u32 {
    if (buf.len < 4) return error.TooShort;
    const len = std.mem.readInt(u32, buf[0..4], .little);
    if (len > MAX_FRAME_SIZE) return error.FrameTooLarge;
    return len;
}

/// Encode a Request as a length-prefixed JSON frame. Caller owns returned slice.
pub fn encodeRequest(allocator: std.mem.Allocator, req: Request) ![]u8 {
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();

    try encodeJson(&aw.writer, req);

    const json = try aw.toOwnedSlice();
    defer allocator.free(json);

    const out = try allocator.alloc(u8, 4 + json.len);
    std.mem.writeInt(u32, out[0..4], @intCast(json.len), .little);
    @memcpy(out[4..], json);
    return out;
}

fn encodeJson(writer: *std.Io.Writer, req: Request) !void {
    switch (req) {
        .create_session => |r| {
            const T = struct { @"type": []const u8, username: []const u8 };
            try std.json.Stringify.value(T{ .@"type" = "create_session", .username = r.username }, .{}, writer);
        },
        .post_auth_message_response => |r| {
            const T = struct { @"type": []const u8, response: ?[]const u8 };
            try std.json.Stringify.value(T{ .@"type" = "post_auth_message_response", .response = r.response }, .{}, writer);
        },
        .start_session => |r| {
            const T = struct { @"type": []const u8, cmd: []const []const u8, env: []const []const u8 };
            try std.json.Stringify.value(T{ .@"type" = "start_session", .cmd = r.cmd, .env = r.env }, .{}, writer);
        },
        .cancel_session => try writer.writeAll("{\"type\":\"cancel_session\"}"),
    }
}

/// Decode a JSON response payload (without the 4-byte prefix). Caller must call
/// freeResponse() when done. Returns error.InvalidJson on parse failure and
/// error.InvalidResponse when the "type" field is absent or malformed.
pub fn decodeResponse(allocator: std.mem.Allocator, json: []const u8) DecodeError!Response {
    const parsed = std.json.parseFromSlice(std.json.Value, allocator, json, .{}) catch return error.InvalidJson;
    defer parsed.deinit();

    const obj = switch (parsed.value) {
        .object => |o| o,
        else => return error.InvalidResponse,
    };

    const type_val = obj.get("type") orelse return error.InvalidResponse;
    const type_str = switch (type_val) {
        .string => |s| s,
        else => return error.InvalidResponse,
    };

    if (std.mem.eql(u8, type_str, "auth_message")) {
        const amt_val = obj.get("auth_message_type") orelse return error.InvalidResponse;
        const am_val = obj.get("auth_message") orelse return error.InvalidResponse;
        const amt_str = switch (amt_val) {
            .string => |s| s,
            else => return error.InvalidResponse,
        };
        const am_str = switch (am_val) {
            .string => |s| s,
            else => return error.InvalidResponse,
        };
        return .{ .auth_message = .{
            .auth_message_type = try allocator.dupe(u8, amt_str),
            .auth_message = try allocator.dupe(u8, am_str),
        } };
    }

    if (std.mem.eql(u8, type_str, "success")) {
        return .success;
    }

    if (std.mem.eql(u8, type_str, "error")) {
        const et_val = obj.get("error_type") orelse return error.InvalidResponse;
        const desc_val = obj.get("description") orelse return error.InvalidResponse;
        const et_str = switch (et_val) {
            .string => |s| s,
            else => return error.InvalidResponse,
        };
        const desc_str = switch (desc_val) {
            .string => |s| s,
            else => return error.InvalidResponse,
        };
        return .{ .@"error" = .{
            .error_type = try allocator.dupe(u8, et_str),
            .description = try allocator.dupe(u8, desc_str),
        } };
    }

    return .{ .unknown = try allocator.dupe(u8, json) };
}

pub fn freeResponse(allocator: std.mem.Allocator, resp: Response) void {
    switch (resp) {
        .auth_message => |r| {
            allocator.free(r.auth_message_type);
            allocator.free(r.auth_message);
        },
        .success => {},
        .@"error" => |r| {
            allocator.free(r.error_type);
            allocator.free(r.description);
        },
        .unknown => |s| allocator.free(s),
    }
}

// ---------------------------------------------------------------------------
// Tests (pure — no OS calls, no libc required).
// ---------------------------------------------------------------------------

test "readFrameLength: correct LE decoding" {
    // 7 in LE: [7, 0, 0, 0]
    const buf = [_]u8{ 7, 0, 0, 0 };
    try std.testing.expectEqual(@as(u32, 7), try readFrameLength(&buf));
}

test "readFrameLength: multi-byte value" {
    // 0x00000101 = 257
    const buf = [_]u8{ 0x01, 0x01, 0x00, 0x00 };
    try std.testing.expectEqual(@as(u32, 257), try readFrameLength(&buf));
}

test "readFrameLength: TooShort on fewer than 4 bytes" {
    const buf = [_]u8{ 1, 2, 3 };
    try std.testing.expectError(error.TooShort, readFrameLength(&buf));
}

test "readFrameLength: empty buffer → TooShort" {
    try std.testing.expectError(error.TooShort, readFrameLength(&[_]u8{}));
}

test "readFrameLength: FrameTooLarge" {
    // MAX_FRAME_SIZE + 1
    const n = MAX_FRAME_SIZE + 1;
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, n, .little);
    try std.testing.expectError(error.FrameTooLarge, readFrameLength(&buf));
}

test "readFrameLength: exactly MAX_FRAME_SIZE is accepted" {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, MAX_FRAME_SIZE, .little);
    try std.testing.expectEqual(MAX_FRAME_SIZE, try readFrameLength(&buf));
}

test "encodeRequest: create_session" {
    const allocator = std.testing.allocator;
    const frame = try encodeRequest(allocator, .{ .create_session = .{ .username = "alice" } });
    defer allocator.free(frame);

    const json_len = std.mem.readInt(u32, frame[0..4], .little);
    try std.testing.expectEqual(@as(u32, @intCast(frame.len - 4)), json_len);

    const json = frame[4..];
    const expected = "{\"type\":\"create_session\",\"username\":\"alice\"}";
    try std.testing.expectEqualStrings(expected, json);
}

test "encodeRequest: post_auth_message_response with value" {
    const allocator = std.testing.allocator;
    const frame = try encodeRequest(allocator, .{ .post_auth_message_response = .{ .response = "secret" } });
    defer allocator.free(frame);

    const json = frame[4..];
    const expected = "{\"type\":\"post_auth_message_response\",\"response\":\"secret\"}";
    try std.testing.expectEqualStrings(expected, json);
}

test "encodeRequest: post_auth_message_response with null" {
    const allocator = std.testing.allocator;
    const frame = try encodeRequest(allocator, .{ .post_auth_message_response = .{ .response = null } });
    defer allocator.free(frame);

    const json = frame[4..];
    const expected = "{\"type\":\"post_auth_message_response\",\"response\":null}";
    try std.testing.expectEqualStrings(expected, json);
}

test "encodeRequest: start_session" {
    const allocator = std.testing.allocator;
    const cmd = [_][]const u8{ "/bin/bash", "--login" };
    const env = [_][]const u8{"TERM=xterm"};
    const frame = try encodeRequest(allocator, .{ .start_session = .{ .cmd = &cmd, .env = &env } });
    defer allocator.free(frame);

    const json = frame[4..];
    const expected = "{\"type\":\"start_session\",\"cmd\":[\"/bin/bash\",\"--login\"],\"env\":[\"TERM=xterm\"]}";
    try std.testing.expectEqualStrings(expected, json);
}

test "encodeRequest: cancel_session" {
    const allocator = std.testing.allocator;
    const frame = try encodeRequest(allocator, .cancel_session);
    defer allocator.free(frame);

    const json = frame[4..];
    const expected = "{\"type\":\"cancel_session\"}";
    try std.testing.expectEqualStrings(expected, json);
}

test "encodeRequest: special chars in username are escaped" {
    const allocator = std.testing.allocator;
    const frame = try encodeRequest(allocator, .{ .create_session = .{ .username = "a\"b\\c" } });
    defer allocator.free(frame);

    const json = frame[4..];
    try std.testing.expect(std.mem.indexOf(u8, json, "\\\"") != null or
        std.mem.indexOf(u8, json, "\\\\") != null);
}

test "encodeRequest: length prefix matches payload length" {
    const allocator = std.testing.allocator;
    const frame = try encodeRequest(allocator, .{ .create_session = .{ .username = "bob" } });
    defer allocator.free(frame);

    const declared = std.mem.readInt(u32, frame[0..4], .little);
    try std.testing.expectEqual(@as(u32, @intCast(frame.len - 4)), declared);
}

test "decodeResponse: auth_message" {
    const allocator = std.testing.allocator;
    const json =
        \\{"type":"auth_message","auth_message_type":"Secret","auth_message":"Password:"}
    ;
    const resp = try decodeResponse(allocator, json);
    defer freeResponse(allocator, resp);

    try std.testing.expect(resp == .auth_message);
    try std.testing.expectEqualStrings("Secret", resp.auth_message.auth_message_type);
    try std.testing.expectEqualStrings("Password:", resp.auth_message.auth_message);
}

test "decodeResponse: auth_message Visible type" {
    const allocator = std.testing.allocator;
    const json =
        \\{"type":"auth_message","auth_message_type":"Visible","auth_message":"Username:"}
    ;
    const resp = try decodeResponse(allocator, json);
    defer freeResponse(allocator, resp);

    try std.testing.expect(resp == .auth_message);
    try std.testing.expectEqualStrings("Visible", resp.auth_message.auth_message_type);
}

test "decodeResponse: success" {
    const allocator = std.testing.allocator;
    const resp = try decodeResponse(allocator, "{\"type\":\"success\"}");
    defer freeResponse(allocator, resp);
    try std.testing.expect(resp == .success);
}

test "decodeResponse: error AuthError" {
    const allocator = std.testing.allocator;
    const json =
        \\{"type":"error","error_type":"AuthError","description":"Authentication failure"}
    ;
    const resp = try decodeResponse(allocator, json);
    defer freeResponse(allocator, resp);

    try std.testing.expect(resp == .@"error");
    try std.testing.expectEqualStrings("AuthError", resp.@"error".error_type);
    try std.testing.expectEqualStrings("Authentication failure", resp.@"error".description);
}

test "decodeResponse: error generic Error type" {
    const allocator = std.testing.allocator;
    const json =
        \\{"type":"error","error_type":"Error","description":"Internal error"}
    ;
    const resp = try decodeResponse(allocator, json);
    defer freeResponse(allocator, resp);

    try std.testing.expect(resp == .@"error");
    try std.testing.expectEqualStrings("Error", resp.@"error".error_type);
}

test "decodeResponse: unknown type stored as raw JSON" {
    const allocator = std.testing.allocator;
    const json = "{\"type\":\"future_thing\",\"data\":42}";
    const resp = try decodeResponse(allocator, json);
    defer freeResponse(allocator, resp);

    try std.testing.expect(resp == .unknown);
}

test "decodeResponse: missing type field → InvalidResponse" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.InvalidResponse, decodeResponse(allocator, "{\"foo\":1}"));
}

test "decodeResponse: not an object → InvalidResponse" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.InvalidResponse, decodeResponse(allocator, "\"hello\""));
}

test "decodeResponse: invalid JSON → InvalidJson" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.InvalidJson, decodeResponse(allocator, "{broken"));
}

test "decodeResponse: auth_message missing field → InvalidResponse" {
    const allocator = std.testing.allocator;
    const json = "{\"type\":\"auth_message\",\"auth_message_type\":\"Secret\"}";
    try std.testing.expectError(error.InvalidResponse, decodeResponse(allocator, json));
}

test "decodeResponse: error missing description → InvalidResponse" {
    const allocator = std.testing.allocator;
    const json = "{\"type\":\"error\",\"error_type\":\"AuthError\"}";
    try std.testing.expectError(error.InvalidResponse, decodeResponse(allocator, json));
}
