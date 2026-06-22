//! Pure-core test aggregator — the root of `zig build test`.
//!
//! Policy: we test the PURE core (parsers, schema codec, state reducers, config
//! mapping, endianness conversion …), not the glue. The GTK / GIO-D-Bus /
//! PipeWire / Wayland callback plumbing is intentionally NOT
//! tested here — keep logic above the seam so it stays reachable from a pure test.
//!
//! As pure modules land, register them so their `test {}` blocks run:
//!
//!     test { _ = @import("core/ipc/envelope.zig"); }
//!     test { _ = @import("services/hyprland/parse.zig"); }
//!
//! (`_ = @import(...)` pulls the module's tests into this binary.)
//!
//! Soft style rule: keep implementation files focused. When a file grows past
//! roughly 500 lines mainly because of tests, prefer moving those tests into a
//! sibling `*_tests.zig` or `tests.zig` and importing that file here.

const std = @import("std");

test "scaffold: test step is wired" {
    try std.testing.expect(true);
}

test {
    _ = @import("core/ipc/broker.zig");
    _ = @import("core/ipc/broker_tests.zig");
    _ = @import("core/ipc/envelope.zig");
    _ = @import("core/ipc/schema.zig");
    _ = @import("core/ipc/schema_tests.zig");
    _ = @import("core/config/tests.zig");
    _ = @import("core/log/log.zig");
    _ = @import("core/assets/resolver.zig");
    _ = @import("services/hyprland/parse.zig");
    _ = @import("services/brightness/sysfs.zig");
    _ = @import("services/sysstat/parser.zig");
    _ = @import("services/power/types.zig");
    _ = @import("services/audio/types.zig");
    _ = @import("services/mpris/types.zig");
    _ = @import("services/network/types.zig");
    _ = @import("services/bluetooth/types.zig");
    _ = @import("services/notifications/types.zig");
    _ = @import("services/auth/proto.zig");
    _ = @import("services/auth/reducer.zig");
    _ = @import("services/auth/polkit_reducer.zig");
    _ = @import("services/greetd/ipc.zig");
    _ = @import("services/greetd/reducer.zig");
}
