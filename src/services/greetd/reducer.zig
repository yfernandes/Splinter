//! Pure greetd session state machine.
//!
//! Phase transitions:
//!   idle       → creating      (authenticate command received)
//!   creating   → prompting     (auth_message received)
//!   creating   → ready         (success received — no prompts needed)
//!   creating   → idle          (error / cancelled / socket_closed)
//!   prompting  → responding    (response_posted)
//!   prompting  → idle          (cancelled / socket_closed)
//!   responding → prompting     (auth_message — another prompt)
//!   responding → ready         (success)
//!   responding → idle          (error / cancelled / socket_closed)
//!   ready      → done          (session_start_sent)
//!   ready      → idle          (cancelled / socket_closed)
//!   done       → done          (terminal; ignores all further events)

const std = @import("std");

pub const Phase = enum { idle, creating, prompting, responding, ready, done };

pub const State = struct {
    phase: Phase = .idle,
};

pub const Event = enum {
    authenticate,
    auth_message,
    response_posted,
    success,
    session_start_sent,
    error_received,
    cancelled,
    socket_closed,
};

pub fn reduce(state: *State, event: Event) Phase {
    switch (state.phase) {
        .idle => switch (event) {
            .authenticate => state.phase = .creating,
            else => {},
        },
        .creating => switch (event) {
            .auth_message => state.phase = .prompting,
            .success => state.phase = .ready,
            .error_received, .cancelled, .socket_closed => state.phase = .idle,
            else => {},
        },
        .prompting => switch (event) {
            .response_posted => state.phase = .responding,
            .cancelled, .socket_closed => state.phase = .idle,
            else => {},
        },
        .responding => switch (event) {
            .auth_message => state.phase = .prompting,
            .success => state.phase = .ready,
            .error_received, .cancelled, .socket_closed => state.phase = .idle,
            else => {},
        },
        .ready => switch (event) {
            .session_start_sent => state.phase = .done,
            .cancelled, .socket_closed => state.phase = .idle,
            else => {},
        },
        .done => {},
    }
    return state.phase;
}

// ---------------------------------------------------------------------------
// Tests (pure — no OS calls, no libc required).
// ---------------------------------------------------------------------------

test "idle → authenticate → creating" {
    var s: State = .{};
    try std.testing.expectEqual(Phase.creating, reduce(&s, .authenticate));
}

test "creating → auth_message → prompting" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    try std.testing.expectEqual(Phase.prompting, reduce(&s, .auth_message));
}

test "creating → success → ready (no prompts needed)" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    try std.testing.expectEqual(Phase.ready, reduce(&s, .success));
}

test "creating → error_received → idle" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    try std.testing.expectEqual(Phase.idle, reduce(&s, .error_received));
}

test "creating → cancelled → idle" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    try std.testing.expectEqual(Phase.idle, reduce(&s, .cancelled));
}

test "creating → socket_closed → idle" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    try std.testing.expectEqual(Phase.idle, reduce(&s, .socket_closed));
}

test "prompting → response_posted → responding" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .auth_message);
    try std.testing.expectEqual(Phase.responding, reduce(&s, .response_posted));
}

test "prompting → cancelled → idle" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .auth_message);
    try std.testing.expectEqual(Phase.idle, reduce(&s, .cancelled));
}

test "prompting → socket_closed → idle" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .auth_message);
    try std.testing.expectEqual(Phase.idle, reduce(&s, .socket_closed));
}

test "responding → auth_message → prompting (another prompt)" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .auth_message);
    _ = reduce(&s, .response_posted);
    try std.testing.expectEqual(Phase.prompting, reduce(&s, .auth_message));
}

test "responding → success → ready" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .auth_message);
    _ = reduce(&s, .response_posted);
    try std.testing.expectEqual(Phase.ready, reduce(&s, .success));
}

test "responding → error_received → idle" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .auth_message);
    _ = reduce(&s, .response_posted);
    try std.testing.expectEqual(Phase.idle, reduce(&s, .error_received));
}

test "ready → session_start_sent → done" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .success);
    try std.testing.expectEqual(Phase.done, reduce(&s, .session_start_sent));
}

test "ready → cancelled → idle" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .success);
    try std.testing.expectEqual(Phase.idle, reduce(&s, .cancelled));
}

test "ready → socket_closed → idle" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .success);
    try std.testing.expectEqual(Phase.idle, reduce(&s, .socket_closed));
}

test "done ignores all events" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .success);
    _ = reduce(&s, .session_start_sent);
    try std.testing.expectEqual(Phase.done, s.phase);

    // All events are no-ops in done
    try std.testing.expectEqual(Phase.done, reduce(&s, .authenticate));
    try std.testing.expectEqual(Phase.done, reduce(&s, .auth_message));
    try std.testing.expectEqual(Phase.done, reduce(&s, .cancelled));
    try std.testing.expectEqual(Phase.done, reduce(&s, .socket_closed));
    try std.testing.expectEqual(Phase.done, reduce(&s, .error_received));
}

test "multi-prompt sequence (creating → prompting → responding → prompting → responding → ready)" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .auth_message); // prompting
    _ = reduce(&s, .response_posted); // responding
    _ = reduce(&s, .auth_message); // prompting again
    _ = reduce(&s, .response_posted); // responding again
    try std.testing.expectEqual(Phase.ready, reduce(&s, .success));
}

test "retry: after error, can authenticate again" {
    var s: State = .{};
    _ = reduce(&s, .authenticate);
    _ = reduce(&s, .auth_message);
    _ = reduce(&s, .response_posted);
    _ = reduce(&s, .error_received); // back to idle
    try std.testing.expectEqual(Phase.idle, s.phase);
    // New session attempt
    try std.testing.expectEqual(Phase.creating, reduce(&s, .authenticate));
}

test "idle ignores non-authenticate events" {
    var s: State = .{};
    try std.testing.expectEqual(Phase.idle, reduce(&s, .auth_message));
    try std.testing.expectEqual(Phase.idle, reduce(&s, .success));
    try std.testing.expectEqual(Phase.idle, reduce(&s, .cancelled));
    try std.testing.expectEqual(Phase.idle, reduce(&s, .socket_closed));
}
