//! Parent↔child pipe frame codec for the PAM auth helper.
//!
//! Wire format (all integers little-endian):
//!
//!   child→parent (prompts and result):
//!     u8  kind       0=prompt, 1=result
//!     For prompt:
//!       u8  style    0=echo_off, 1=echo_on, 2=error_msg, 3=text_info
//!       u32 id
//!       u32 msg_len
//!       u8[msg_len]  message
//!     For result:
//!       u8  ok       0=fail, 1=success
//!       i32 pam_status
//!       u32 msg_len  (0 = no message)
//!       u8[msg_len]  message
//!
//!   parent→child (responses):
//!     u32 id
//!     u32 text_len  (0 = null response, for error_msg/text_info)
//!     u8[text_len]  text

const std = @import("std");

pub const FrameKind = enum(u8) { prompt = 0, result = 1 };

pub const PromptStyle = enum(u8) {
    echo_off = 0,
    echo_on = 1,
    error_msg = 2,
    text_info = 3,
};

pub const PromptFrame = struct {
    style: PromptStyle,
    id: u32,
    message: []const u8,
};

pub const ResultFrame = struct {
    ok: bool,
    pam_status: i32,
    message: ?[]const u8,
};

pub const ResponseFrame = struct {
    id: u32,
    /// null means no response (PAM info/error messages).
    text: ?[]const u8,
};

// ---------------------------------------------------------------------------
// Slice-based encoding (used by child C code and tests).
// ---------------------------------------------------------------------------

/// Encode a prompt frame into buf.  Returns bytes written.
/// buf must be at least 10 + message.len bytes.
pub fn encodePrompt(buf: []u8, frame: PromptFrame) usize {
    buf[0] = @intFromEnum(FrameKind.prompt);
    buf[1] = @intFromEnum(frame.style);
    std.mem.writeInt(u32, buf[2..6], frame.id, .little);
    std.mem.writeInt(u32, buf[6..10], @intCast(frame.message.len), .little);
    @memcpy(buf[10..][0..frame.message.len], frame.message);
    return 10 + frame.message.len;
}

/// Encode a result frame into buf.  Returns bytes written.
pub fn encodeResult(buf: []u8, frame: ResultFrame) usize {
    const msg = frame.message orelse "";
    buf[0] = @intFromEnum(FrameKind.result);
    buf[1] = if (frame.ok) 1 else 0;
    std.mem.writeInt(i32, buf[2..6], frame.pam_status, .little);
    std.mem.writeInt(u32, buf[6..10], @intCast(msg.len), .little);
    @memcpy(buf[10..][0..msg.len], msg);
    return 10 + msg.len;
}

/// Encode a response frame into buf.  Returns bytes written.
pub fn encodeResponse(buf: []u8, resp: ResponseFrame) usize {
    const text = resp.text orelse "";
    std.mem.writeInt(u32, buf[0..4], resp.id, .little);
    std.mem.writeInt(u32, buf[4..8], @intCast(text.len), .little);
    @memcpy(buf[8..][0..text.len], text);
    return 8 + text.len;
}

// ---------------------------------------------------------------------------
// Slice-based decoding (pure, no I/O).
// ---------------------------------------------------------------------------

pub const DecodeError = error{ TooShort, ProtocolError, MessageTooLong, OutOfMemory };

pub const ChildFrame = union(FrameKind) {
    prompt: PromptFrame,
    result: ResultFrame,
};

/// Decode one child frame from `buf`.
/// Returned strings point into `buf` (no allocation).  `consumed` is bytes used.
pub fn decodeChildFrame(buf: []const u8) DecodeError!struct { frame: ChildFrame, consumed: usize } {
    if (buf.len < 1) return error.TooShort;
    switch (buf[0]) {
        @intFromEnum(FrameKind.prompt) => {
            if (buf.len < 10) return error.TooShort;
            const style: PromptStyle = switch (buf[1]) {
                0 => .echo_off,
                1 => .echo_on,
                2 => .error_msg,
                3 => .text_info,
                else => return error.ProtocolError,
            };
            const id = std.mem.readInt(u32, buf[2..6], .little);
            const msg_len = std.mem.readInt(u32, buf[6..10], .little);
            if (msg_len > 4096) return error.MessageTooLong;
            if (buf.len < 10 + msg_len) return error.TooShort;
            return .{
                .frame = .{ .prompt = .{ .style = style, .id = id, .message = buf[10..][0..msg_len] } },
                .consumed = 10 + msg_len,
            };
        },
        @intFromEnum(FrameKind.result) => {
            if (buf.len < 10) return error.TooShort;
            const ok = buf[1] != 0;
            const pam_status = std.mem.readInt(i32, buf[2..6], .little);
            const msg_len = std.mem.readInt(u32, buf[6..10], .little);
            if (msg_len > 512) return error.MessageTooLong;
            if (buf.len < 10 + msg_len) return error.TooShort;
            const message: ?[]const u8 = if (msg_len > 0) buf[10..][0..msg_len] else null;
            return .{
                .frame = .{ .result = .{ .ok = ok, .pam_status = pam_status, .message = message } },
                .consumed = 10 + msg_len,
            };
        },
        else => return error.ProtocolError,
    }
}

/// Decode a response frame from `buf`.  No allocation; caller owns buf.
pub fn decodeResponse(buf: []const u8) DecodeError!struct { resp: ResponseFrame, consumed: usize } {
    if (buf.len < 8) return error.TooShort;
    const id = std.mem.readInt(u32, buf[0..4], .little);
    const text_len = std.mem.readInt(u32, buf[4..8], .little);
    if (text_len > 4096) return error.MessageTooLong;
    if (buf.len < 8 + text_len) return error.TooShort;
    const text: ?[]const u8 = if (text_len > 0) buf[8..][0..text_len] else null;
    return .{
        .resp = .{ .id = id, .text = text },
        .consumed = 8 + text_len,
    };
}

// ---------------------------------------------------------------------------
// Tests (pure — no OS calls, no libc required).
// ---------------------------------------------------------------------------

test "encodePrompt / decodeChildFrame round-trip" {
    var buf: [256]u8 = undefined;
    const frame = PromptFrame{ .style = .echo_off, .id = 42, .message = "Password:" };
    const n = encodePrompt(&buf, frame);
    const result = try decodeChildFrame(buf[0..n]);
    try std.testing.expectEqual(PromptStyle.echo_off, result.frame.prompt.style);
    try std.testing.expectEqual(@as(u32, 42), result.frame.prompt.id);
    try std.testing.expectEqualStrings("Password:", result.frame.prompt.message);
    try std.testing.expectEqual(n, result.consumed);
}

test "encodeResult / decodeChildFrame round-trip (success, no message)" {
    var buf: [64]u8 = undefined;
    const frame = ResultFrame{ .ok = true, .pam_status = 0, .message = null };
    const n = encodeResult(&buf, frame);
    const result = try decodeChildFrame(buf[0..n]);
    try std.testing.expectEqual(true, result.frame.result.ok);
    try std.testing.expectEqual(@as(i32, 0), result.frame.result.pam_status);
    try std.testing.expect(result.frame.result.message == null);
}

test "encodeResult / decodeChildFrame round-trip (failure with message)" {
    var buf: [256]u8 = undefined;
    const frame = ResultFrame{ .ok = false, .pam_status = 7, .message = "Auth failed" };
    const n = encodeResult(&buf, frame);
    const result = try decodeChildFrame(buf[0..n]);
    try std.testing.expectEqual(false, result.frame.result.ok);
    try std.testing.expectEqual(@as(i32, 7), result.frame.result.pam_status);
    try std.testing.expectEqualStrings("Auth failed", result.frame.result.message.?);
}

test "encodeResponse / decodeResponse round-trip (with text)" {
    var buf: [64]u8 = undefined;
    const n = encodeResponse(&buf, .{ .id = 7, .text = "hunter2" });
    const result = try decodeResponse(buf[0..n]);
    try std.testing.expectEqual(@as(u32, 7), result.resp.id);
    try std.testing.expectEqualStrings("hunter2", result.resp.text.?);
}

test "encodeResponse / decodeResponse round-trip (null response)" {
    var buf: [64]u8 = undefined;
    const n = encodeResponse(&buf, .{ .id = 3, .text = null });
    const result = try decodeResponse(buf[0..n]);
    try std.testing.expectEqual(@as(u32, 3), result.resp.id);
    try std.testing.expect(result.resp.text == null);
}

test "decodeChildFrame: unknown kind → ProtocolError" {
    const buf = [_]u8{0xFF};
    try std.testing.expectError(error.ProtocolError, decodeChildFrame(&buf));
}

test "decodeChildFrame: truncated buffer → TooShort" {
    var buf: [5]u8 = undefined;
    buf[0] = 0; // prompt kind
    try std.testing.expectError(error.TooShort, decodeChildFrame(&buf));
}

test "decode prompt with echo_on style" {
    var buf: [64]u8 = undefined;
    const frame = PromptFrame{ .style = .echo_on, .id = 1, .message = "Username:" };
    const n = encodePrompt(&buf, frame);
    const result = try decodeChildFrame(buf[0..n]);
    try std.testing.expectEqual(PromptStyle.echo_on, result.frame.prompt.style);
    try std.testing.expectEqualStrings("Username:", result.frame.prompt.message);
}

test "decode info/error prompt styles" {
    var buf: [64]u8 = undefined;
    for ([_]PromptStyle{ .error_msg, .text_info }) |style| {
        const n = encodePrompt(&buf, .{ .style = style, .id = 0, .message = "msg" });
        const result = try decodeChildFrame(buf[0..n]);
        try std.testing.expectEqual(style, result.frame.prompt.style);
    }
}

test "consecutive frames in buffer" {
    var buf: [512]u8 = undefined;
    const n1 = encodePrompt(&buf, .{ .style = .echo_off, .id = 0, .message = "pw:" });
    const n2 = encodeResult(buf[n1..], .{ .ok = true, .pam_status = 0, .message = null });

    const r1 = try decodeChildFrame(buf[0..n1 + n2]);
    try std.testing.expect(r1.frame == .prompt);
    const r2 = try decodeChildFrame(buf[r1.consumed..n1 + n2]);
    try std.testing.expect(r2.frame == .result);
}
