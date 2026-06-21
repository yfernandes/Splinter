---
id: M04-T02
title: System stats (procfs/statvfs) service
milestone: M04
status: done
priority: P1
estimate: M
depends_on: [M01-T02]
tags: [sysstat, procfs, service]
---

## Objective

Publish CPU usage, memory usage, and disk usage on the bus, sampled on a configurable
interval. Pure Zig — no D-Bus, no GTK — and a clean test of the polling-service pattern.

## Context

- QuickShell doesn't implement these natively; research provides the standard Linux approach:
  `/proc/stat`, `/proc/meminfo`, `statvfs` (research §5, aux).

## Acceptance criteria

- [ ] CPU%: read `/proc/stat`, compute from deltas between samples (total vs idle); per-core
      optional.
- [ ] Memory: parse `/proc/meminfo` (`MemTotal`, `MemAvailable`); report used/total/percent.
- [ ] Disk: `statvfs` on configured mountpoints (default `/`); free/total from
      `f_bavail * f_frsize`.
- [ ] Poll interval from config (default 1–2s); a single timer drives all three.
- [ ] Channels `system.cpu`, `system.memory`, `system.disk` with documented payloads.
- [ ] Parsers unit-tested against captured `/proc` samples.

## Implementation notes

- Use a GLib timeout (`g_timeout_add`) on the main loop to drive sampling so it shares the
  one loop — or a Zig timer thread that marshals via the M01 rule. Prefer the GLib timeout
  (no extra thread, callbacks already on main thread).
- Keep parsing pure (slice in → struct out) for testing; see research §5 `getMemoryInfo`
  sketch.
- CPU% needs state between samples (previous totals) — hold it in the service struct.

## Open questions

- Per-core CPU and network throughput counters (`/proc/net/dev`) — defer to a follow-up;
  v1 is aggregate CPU/mem/disk.

## References

- research §5 (procfs/statvfs sketches), M01-T02
