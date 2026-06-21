const std = @import("std");

/// Aggregate CPU jiffie sample from the first line of /proc/stat.
pub const CpuSample = struct {
    total: u64,
    idle: u64,
};

/// Memory figures in kB from /proc/meminfo.
pub const MemInfo = struct {
    total_kb: u64,
    available_kb: u64,
};

pub const ParseError = error{
    MissingCpuLine,
    InvalidNumber,
    TooFewFields,
    MissingMemTotal,
    MissingMemAvailable,
};

/// Parse the aggregate CPU line from a /proc/stat content slice.
/// Fields: user nice system idle iowait irq softirq steal guest guest_nice
pub fn parseProcStat(content: []const u8) ParseError!CpuSample {
    var lines = std.mem.splitScalar(u8, content, '\n');
    const first = lines.next() orelse return error.MissingCpuLine;
    if (!std.mem.startsWith(u8, first, "cpu")) return error.MissingCpuLine;
    // skip "cpu" and any leading spaces
    var rest = first[3..];
    while (rest.len > 0 and rest[0] == ' ') rest = rest[1..];

    var fields: [10]u64 = .{0} ** 10;
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, rest, ' ');
    while (it.next()) |tok| {
        if (tok.len == 0) continue;
        if (count >= fields.len) break;
        fields[count] = std.fmt.parseInt(u64, tok, 10) catch return error.InvalidNumber;
        count += 1;
    }
    if (count < 5) return error.TooFewFields;

    // idle includes idle(3) + iowait(4) — both are "doing nothing" time
    const idle = fields[3] + fields[4];
    var total: u64 = 0;
    for (fields[0..count]) |v| total += v;
    return .{ .total = total, .idle = idle };
}

/// CPU usage percent from two consecutive /proc/stat samples. Returns 0.0 when
/// delta_total is zero (identical samples or clock wrap).
pub fn cpuPercent(prev: CpuSample, curr: CpuSample) f64 {
    if (curr.total <= prev.total) return 0.0;
    const d_total = curr.total - prev.total;
    const d_idle: u64 = if (curr.idle >= prev.idle) curr.idle - prev.idle else 0;
    if (d_total <= d_idle) return 0.0;
    const busy: f64 = @floatFromInt(d_total - d_idle);
    const total: f64 = @floatFromInt(d_total);
    return busy / total * 100.0;
}

/// Parse MemTotal and MemAvailable (kB) from a /proc/meminfo content slice.
pub fn parseProcMeminfo(content: []const u8) ParseError!MemInfo {
    var total: ?u64 = null;
    var avail: ?u64 = null;

    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |line| {
        if (total != null and avail != null) break;
        if (std.mem.startsWith(u8, line, "MemTotal:")) {
            total = parseKbLine(line);
        } else if (std.mem.startsWith(u8, line, "MemAvailable:")) {
            avail = parseKbLine(line);
        }
    }

    return .{
        .total_kb = total orelse return error.MissingMemTotal,
        .available_kb = avail orelse return error.MissingMemAvailable,
    };
}

/// Parse a single "Key:    VALUE kB" line and return VALUE.
fn parseKbLine(line: []const u8) ?u64 {
    const colon = std.mem.indexOfScalar(u8, line, ':') orelse return null;
    const rest = std.mem.trimStart(u8, line[colon + 1 ..], " \t");
    const end = std.mem.indexOfAny(u8, rest, " \t") orelse rest.len;
    return std.fmt.parseInt(u64, rest[0..end], 10) catch null;
}

// ---- Tests ----

const proc_stat_sample =
    \\cpu  362152 848 101073 3572692 9614 0 5765 0 0 0
    \\cpu0 90053 212 25268 893173 2403 0 1441 0 0 0
    \\cpu1 90538 212 25268 893173 2403 0 1441 0 0 0
;

const proc_meminfo_sample =
    \\MemTotal:       16316272 kB
    \\MemFree:         5420036 kB
    \\MemAvailable:    9483024 kB
    \\Buffers:          261584 kB
    \\Cached:          4345388 kB
;

test "parseProcStat: aggregate cpu line" {
    const s = try parseProcStat(proc_stat_sample);
    // user+nice+system+idle+iowait+irq+softirq+steal = 362152+848+101073+3572692+9614+0+5765+0
    const expected_total: u64 = 362152 + 848 + 101073 + 3572692 + 9614 + 0 + 5765 + 0;
    const expected_idle: u64 = 3572692 + 9614;
    try std.testing.expectEqual(expected_total, s.total);
    try std.testing.expectEqual(expected_idle, s.idle);
}

test "cpuPercent: normal delta" {
    const prev: CpuSample = .{ .total = 1000, .idle = 800 };
    const curr: CpuSample = .{ .total = 1100, .idle = 870 };
    // d_total=100, d_idle=70 → busy=30 → 30%
    const pct = cpuPercent(prev, curr);
    try std.testing.expectApproxEqAbs(@as(f64, 30.0), pct, 0.001);
}

test "cpuPercent: identical samples" {
    const s: CpuSample = .{ .total = 1000, .idle = 800 };
    try std.testing.expectEqual(@as(f64, 0.0), cpuPercent(s, s));
}

test "cpuPercent: 0% idle (100% busy)" {
    const prev: CpuSample = .{ .total = 1000, .idle = 500 };
    const curr: CpuSample = .{ .total = 1200, .idle = 500 };
    // d_total=200, d_idle=0 → 100%
    const pct = cpuPercent(prev, curr);
    try std.testing.expectApproxEqAbs(@as(f64, 100.0), pct, 0.001);
}

test "parseProcMeminfo: parses MemTotal and MemAvailable" {
    const m = try parseProcMeminfo(proc_meminfo_sample);
    try std.testing.expectEqual(@as(u64, 16316272), m.total_kb);
    try std.testing.expectEqual(@as(u64, 9483024), m.available_kb);
}

test "parseProcMeminfo: missing field returns error" {
    const no_avail = "MemTotal:       16316272 kB\nMemFree: 100 kB\n";
    try std.testing.expectError(error.MissingMemAvailable, parseProcMeminfo(no_avail));

    const no_total = "MemAvailable:   9483024 kB\n";
    try std.testing.expectError(error.MissingMemTotal, parseProcMeminfo(no_total));
}

test "parseProcStat: wrong first line" {
    try std.testing.expectError(error.MissingCpuLine, parseProcStat("bogus line\n"));
    try std.testing.expectError(error.MissingCpuLine, parseProcStat(""));
}
