# `shell/` — reference bundle

The minimal zig-shell UI bundle used to develop and exercise the framework. This is the
**reference / test harness** — not "the shell". End users supply their own bundle via
`zig-shell <path-to-bundle>`.

For the SDK developer guide (IpcClient API, Store helper, mock-mode dev loop), see
[`../sdk/README.md`](../sdk/README.md).

## Building

```sh
cd shell && npm install && npm run build   # one-off
cd shell && npm run watch                  # rebuild on change (use with zig build run -Ddev=true)
cd shell && npm run dev                    # esbuild serve on :8080 (browser dev loop)
```

## Type-checking

```sh
cd shell && npm run typecheck
```
