//! Pure auth conversation state machine.
//!
//! State lives here; I/O (fork, pipes, GLib, broker) lives in service.zig.
//! Testable without any system calls.

const std = @import("std");

pub const Phase = enum {
    idle,
    waiting_prompt,
    waiting_response,
    done,
};

pub const ConversationState = struct {
    id: []const u8,
    phase: Phase = .idle,
    next_prompt_id: u32 = 0,
    pending_prompt_id: ?u32 = null,
};

pub const Event = union(enum) {
    begun,
    prompt_received: u32,
    response_sent,
    result_received: bool,
    cancelled,
    child_crashed,
};

/// Apply an event to state, returning the new phase.
/// Caller owns the state and must not free `id` between calls.
pub fn reduce(state: *ConversationState, event: Event) Phase {
    switch (state.phase) {
        .idle => switch (event) {
            .begun => {
                state.phase = .waiting_prompt;
                state.next_prompt_id = 0;
                state.pending_prompt_id = null;
            },
            else => {},
        },
        .waiting_prompt => switch (event) {
            .prompt_received => |id| {
                state.pending_prompt_id = id;
                state.next_prompt_id = id + 1;
                state.phase = .waiting_response;
            },
            .result_received => |ok| {
                _ = ok;
                state.phase = .done;
            },
            .cancelled, .child_crashed => {
                state.phase = .done;
            },
            else => {},
        },
        .waiting_response => switch (event) {
            .response_sent => {
                state.pending_prompt_id = null;
                state.phase = .waiting_prompt;
            },
            .result_received => |ok| {
                _ = ok;
                state.phase = .done;
            },
            .cancelled, .child_crashed => {
                state.phase = .done;
            },
            else => {},
        },
        .done => {},
    }
    return state.phase;
}

test "idle → begun → waiting_prompt" {
    var s = ConversationState{ .id = "test-1" };
    try std.testing.expectEqual(Phase.idle, s.phase);
    const p = reduce(&s, .begun);
    try std.testing.expectEqual(Phase.waiting_prompt, p);
}

test "prompt_received → waiting_response" {
    var s = ConversationState{ .id = "test-2" };
    _ = reduce(&s, .begun);
    const p = reduce(&s, .{ .prompt_received = 0 });
    try std.testing.expectEqual(Phase.waiting_response, p);
    try std.testing.expectEqual(@as(?u32, 0), s.pending_prompt_id);
}

test "response_sent → back to waiting_prompt" {
    var s = ConversationState{ .id = "test-3" };
    _ = reduce(&s, .begun);
    _ = reduce(&s, .{ .prompt_received = 0 });
    const p = reduce(&s, .response_sent);
    try std.testing.expectEqual(Phase.waiting_prompt, p);
    try std.testing.expect(s.pending_prompt_id == null);
}

test "result_received from waiting_prompt → done" {
    var s = ConversationState{ .id = "test-4" };
    _ = reduce(&s, .begun);
    const p = reduce(&s, .{ .result_received = true });
    try std.testing.expectEqual(Phase.done, p);
}

test "result_received from waiting_response → done" {
    var s = ConversationState{ .id = "test-5" };
    _ = reduce(&s, .begun);
    _ = reduce(&s, .{ .prompt_received = 0 });
    const p = reduce(&s, .{ .result_received = false });
    try std.testing.expectEqual(Phase.done, p);
}

test "child_crash is treated as done" {
    var s = ConversationState{ .id = "test-6" };
    _ = reduce(&s, .begun);
    const p = reduce(&s, .child_crashed);
    try std.testing.expectEqual(Phase.done, p);
}

test "done state ignores further events" {
    var s = ConversationState{ .id = "test-7" };
    _ = reduce(&s, .begun);
    _ = reduce(&s, .{ .result_received = true });
    const p = reduce(&s, .begun);
    try std.testing.expectEqual(Phase.done, p);
}

test "cancel from waiting_response → done" {
    var s = ConversationState{ .id = "test-8" };
    _ = reduce(&s, .begun);
    _ = reduce(&s, .{ .prompt_received = 0 });
    const p = reduce(&s, .cancelled);
    try std.testing.expectEqual(Phase.done, p);
}

test "multi-prompt sequence increments next_prompt_id" {
    var s = ConversationState{ .id = "test-9" };
    _ = reduce(&s, .begun);
    _ = reduce(&s, .{ .prompt_received = 0 });
    _ = reduce(&s, .response_sent);
    _ = reduce(&s, .{ .prompt_received = 1 });
    _ = reduce(&s, .response_sent);
    try std.testing.expectEqual(@as(u32, 2), s.next_prompt_id);
}
