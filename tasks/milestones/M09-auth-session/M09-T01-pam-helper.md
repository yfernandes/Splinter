---
id: M09-T01
title: PAM subprocess helper
milestone: M09
status: in-progress
priority: P1
estimate: L
depends_on: [M01-T02]
tags: [auth, pam, security, service]
---

## Objective

Authenticate the user via PAM without ever blocking the shell's main loop, by forking a
helper subprocess that runs the blocking PAM conversation and relays prompts/results over
pipes. This is what M08-T02's lock screen calls to unlock.

## Context

- Research §6 aux: `fork(2)` a child that calls `pam_start`/`pam_authenticate`; the child
  relays the PAM conversation (prompts) to the parent over `pipe(2)`, so the parent (GTK main
  loop) never blocks.

## Acceptance criteria

- [ ] A helper process runs the PAM conversation for a given service/user.
- [ ] Parent↔child protocol over pipes: child emits prompts (echo/no-echo), parent supplies
      responses, child returns final success/failure.
- [ ] Core exposes `auth.begin`/`auth.respond` style bus commands so the lock UI can drive a
      multi-step conversation (handles prompts beyond a single password).
- [ ] Passwords are not logged, not written to disk, and zeroed after submission.
- [ ] Child failure/crash is handled (treated as auth failure, no hang).
- [ ] Integrates with M08-T02: successful auth triggers `unlock_and_destroy`.

## Implementation notes

- The child links `-lpam`; the conversation function bridges to the pipe. Keep the child tiny
  and audited.
- Run the child's pipe fds as GLib IO watches on the main loop so the parent stays async.
- Treat this as security-critical: minimal surface, no dynamic eval, explicit zeroing of
  secret buffers. Schedule a security review (the repo has a `/security-review` command).
- **Library Evaluation Note:** Evaluated **`zig-pam`** (by `AshAmetrine`) as a minimal wrapper around standard Linux `libpam` C calls. It provides typed flags and conversation helpers. Since the helper process is tiny and fork-per-attempt is preferred, linking standard C `libpam` directly via `@cImport` or using `zig-pam` are both viable choices.

## Open questions

- One persistent helper vs fork-per-attempt. Fork-per-attempt is simpler and safer (fresh
  state, no lingering secrets); prefer it unless latency demands otherwise.

## References

- research §6 aux (PAM subprocess), feeds M08-T02 unlock, M01-T02 (commands)
