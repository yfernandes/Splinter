# Hyprland compatibility notes

## 0.55 — Lua socket protocol

Hyprland 0.55 replaced the old plaintext socket protocol with a Lua evaluator.
Every command sent to `.socket.sock` is now wrapped in `return hl.dispatch(...)` and
evaluated as Lua. The old format `dispatch workspace 3` is no longer valid.

### Impact on `hyprland.dispatch`

The `hyprland.dispatch` IPC command's payload changed from `{ dispatcher, args }` to
`{ cmd }`, where `cmd` is a raw Lua dispatch expression passed directly to `hl.dispatch`.

**Old (pre-0.55):**
```ts
ipc.command('hyprland.dispatch', { dispatcher: 'workspace', args: '3' })
```

**New (0.55+):**
```ts
ipc.command('hyprland.dispatch', { cmd: 'hl.dsp.focus({ workspace = 3 })' })
```

### Common dispatch expressions

```ts
// Switch to workspace — use numeric ID (not string name; string names silently no-op)
{ cmd: 'hl.dsp.focus({ workspace = 3 })' }

// Workspace selector strings work for special selectors only
{ cmd: 'hl.dsp.focus({ workspace = "+1" })' }
{ cmd: 'hl.dsp.focus({ workspace = "name:Web" })' }
{ cmd: 'hl.dsp.focus({ workspace = "previous" })' }

// Restrict switch to current monitor
{ cmd: 'hl.dsp.focus({ workspace = 3, on_current_monitor = true })' }

// Window operations
{ cmd: 'hl.dsp.window.close()' }
{ cmd: 'hl.dsp.window.float({ action = "toggle" })' }
```

### How we found the right format

The error messages Hyprland emits are useful but initially misleading:

1. First error: `')' expected near '10'` — the old bare string `dispatch workspace 10`
   is now parsed as Lua `hl.dispatch(workspace 10)`, which is a syntax error.

2. Second error: `attempt to call a nil value (global 'workspace')` — quoting only the
   args (`dispatch workspace [[10]]`) leaves the dispatcher name as a bare Lua identifier
   that doesn't exist.

3. Third error: `hl.dispatch: expected a dispatcher` — combining both as one string
   (`dispatch [[workspace 10]]`) passes the right type but not the right shape; `hl.dispatch`
   now expects an `hl.dsp.*` object, not a string.

4. Working: `dispatch hl.dsp.focus({ workspace = 3 })` — confirmed via direct socket
   probe (returns `ok` and `j/activeworkspace` reflects the change).

The pattern to debug future breakage: probe `.socket.sock` directly with Python's
`socket.AF_UNIX` to test expressions in isolation before touching Zig code.

### References

- [Hyprland dispatchers wiki](https://wiki.hyprland.org/Configuring/Dispatchers/)
- `src/services/hyprland/service.zig` — `handleDispatch`
- `sdk/lib/ipc-types.ts` — `CommandArgs['hyprland.dispatch']`
