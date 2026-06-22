//! Pure polkit request state machine.
//!
//! One `State` per pending/active polkit authentication request.
//! The cookie from polkit is used as the stable request identifier.
//!
//! Phase transitions:
//!   pending → active        (session started)
//!   active  → prompting     (session emitted "request")
//!   prompting → active      (response sent; more prompts may follow)
//!   {active,prompting} → done  (completed or cancelled)
//!   pending → done          (cancelled before session started)

const std = @import("std");

pub const Phase = enum {
    pending,   // in queue, session not yet started
    active,    // session running, waiting for first prompt or completion
    prompting, // session asked for input, waiting for UI response
    done,
};

pub const State = struct {
    cookie: []const u8,
    phase: Phase = .pending,
    pending_prompt_id: ?u32 = null,
};

pub const Event = union(enum) {
    session_started,
    prompt_received: u32,
    response_sent,
    completed: bool,
    cancelled,
};

pub fn reduce(state: *State, event: Event) Phase {
    switch (state.phase) {
        .pending => switch (event) {
            .session_started => state.phase = .active,
            .cancelled => state.phase = .done,
            else => {},
        },
        .active => switch (event) {
            .prompt_received => |id| {
                state.pending_prompt_id = id;
                state.phase = .prompting;
            },
            .completed, .cancelled => state.phase = .done,
            else => {},
        },
        .prompting => switch (event) {
            .response_sent => {
                state.pending_prompt_id = null;
                state.phase = .active;
            },
            .completed, .cancelled => state.phase = .done,
            else => {},
        },
        .done => {},
    }
    return state.phase;
}

// ---------------------------------------------------------------------------
// Tests (pure — no OS calls, no libc required).
// ---------------------------------------------------------------------------

test "pending → session_started → active" {
    var s = State{ .cookie = "c1" };
    try std.testing.expectEqual(Phase.pending, s.phase);
    try std.testing.expectEqual(Phase.active, reduce(&s, .session_started));
}

test "active → prompt_received → prompting, records id" {
    var s = State{ .cookie = "c2" };
    _ = reduce(&s, .session_started);
    const p = reduce(&s, .{ .prompt_received = 7 });
    try std.testing.expectEqual(Phase.prompting, p);
    try std.testing.expectEqual(@as(?u32, 7), s.pending_prompt_id);
}

test "prompting → response_sent → active, clears prompt id" {
    var s = State{ .cookie = "c3" };
    _ = reduce(&s, .session_started);
    _ = reduce(&s, .{ .prompt_received = 0 });
    const p = reduce(&s, .response_sent);
    try std.testing.expectEqual(Phase.active, p);
    try std.testing.expect(s.pending_prompt_id == null);
}

test "active → completed → done" {
    var s = State{ .cookie = "c4" };
    _ = reduce(&s, .session_started);
    try std.testing.expectEqual(Phase.done, reduce(&s, .{ .completed = true }));
}

test "prompting → completed → done" {
    var s = State{ .cookie = "c5" };
    _ = reduce(&s, .session_started);
    _ = reduce(&s, .{ .prompt_received = 0 });
    try std.testing.expectEqual(Phase.done, reduce(&s, .{ .completed = false }));
}

test "pending → cancelled → done" {
    var s = State{ .cookie = "c6" };
    try std.testing.expectEqual(Phase.done, reduce(&s, .cancelled));
}

test "prompting → cancelled → done" {
    var s = State{ .cookie = "c7" };
    _ = reduce(&s, .session_started);
    _ = reduce(&s, .{ .prompt_received = 0 });
    try std.testing.expectEqual(Phase.done, reduce(&s, .cancelled));
}

test "done ignores further events" {
    var s = State{ .cookie = "c8" };
    _ = reduce(&s, .session_started);
    _ = reduce(&s, .{ .completed = true });
    try std.testing.expectEqual(Phase.done, reduce(&s, .session_started));
    try std.testing.expectEqual(Phase.done, reduce(&s, .cancelled));
}

test "multi-prompt sequence" {
    var s = State{ .cookie = "c9" };
    _ = reduce(&s, .session_started);
    _ = reduce(&s, .{ .prompt_received = 0 });
    _ = reduce(&s, .response_sent);
    _ = reduce(&s, .{ .prompt_received = 1 });
    try std.testing.expectEqual(@as(?u32, 1), s.pending_prompt_id);
    try std.testing.expectEqual(Phase.prompting, s.phase);
    _ = reduce(&s, .response_sent);
    try std.testing.expectEqual(Phase.active, s.phase);
}
