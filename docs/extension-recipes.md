# Extension recipes

This document covers the three extension surfaces zig-shell exposes:

| Surface                      | Where code runs     | Use it for                                                     |
| ---------------------------- | ------------------- | -------------------------------------------------------------- |
| **Lua config** (`shell.lua`) | Inside the daemon   | Config-as-code, event hooks, issuing commands                  |
| **Out-of-process plugin**    | Separate process    | New data sources, long-running services, external integrations |
| **`shell-ctl`**              | One-shot CLI client | Hyprland keybinds, scripts, pipe-to-jq workflows               |

Each recipe below is self-contained and copy-pasteable.

---

## Recipe 1 — React to an event (Lua)

Subscribe to a broker event in `shell.lua` and issue a command in response.

```lua
-- ~/.config/zig-shell/shell.lua

-- React to Hyprland workspace changes.
subscribe("hyprland.activeworkspace", function(ev)
  -- ev = { id: number, name: string, monitor: string }
  if ev.id == 1 then
    -- Switch brightness when landing on workspace 1.
    command("brightness.set", { value = 0.8 })
  end
end)

-- Config is still required; subscriptions and config are independent.
return {
  ui_path  = os.getenv("HOME") .. "/my-shell",
  log_level = "info",
}
```

### Available event channels

A selection of built-in event channels (full list in `src/core/ipc/schema.zig`):

| Channel                    | Payload fields                             |
| -------------------------- | ------------------------------------------ |
| `hyprland.activeworkspace` | `id`, `name`, `monitor`                    |
| `hyprland.activewindow`    | `class`, `title`                           |
| `hyprland.workspaces`      | `workspaces[]`                             |
| `audio.sink.default`       | `volume`, `muted`                          |
| `power.battery`            | `present`, `state`, `percent`, `onBattery` |
| `system.cpu`               | `percent`                                  |
| `system.memory`            | `total_kb`, `available_kb`, `percent`      |
| `notifications.posted`     | `id`, `appName`, `summary`, `body`, …      |

Wildcard subscriptions are supported: `subscribe("hyprland.*", fn)` fires for every
`hyprland.` channel.

### Available command channels

| Channel             | Args                   | Reply                  |
| ------------------- | ---------------------- | ---------------------- |
| `hyprland.dispatch` | `{ dispatcher, args }` | `{ ok }`               |
| `hyprland.focus`    | `{ target }`           | `{ focused }`          |
| `brightness.set`    | `{ value }`            | `{ ok, value, error }` |
| `audio.setVolume`   | `{ id, volume }`       | `{ ok }`               |
| `audio.setMute`     | `{ id, muted }`        | `{ ok }`               |

Full schema in `src/core/ipc/schema.zig`.

---

## Recipe 2 — Add a custom widget data source (plugin)

A plugin is a subprocess that connects to the daemon socket and publishes events on an
`ext.<name>.*` channel. The UI subscribes to those channels like any other.

This example is a Python plugin that publishes a custom metric every 30 seconds.

### Step 1 — Write the plugin

```python
#!/usr/bin/env python3
# plugins/sysload/sysload.py
"""Publishes 1-minute load average as ext.sysload.load every 30 s."""

import json, os, socket, sys, time

SOCKET = os.environ.get("ZIG_SHELL_SOCKET", "/tmp/zig-shell/ipc.sock")

def send(sock, msg):
    sock.sendall((json.dumps(msg, separators=(",", ":")) + "\n").encode())

def main():
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        sock.connect(SOCKET)
    except Exception as e:
        print(f"[sysload] connect failed: {e}", file=sys.stderr)
        sys.exit(1)

    # Handshake: declare this plugin's identity and channels.
    send(sock, {
        "v": 1,
        "type": "identify",
        "payload": {
            "name": "sysload",
            "min_core_version": 1,
            "channels": {
                "events":   ["ext.sysload.load"],
                "commands": [],
            },
            "subscribe": [],   # no built-in channels needed
        },
    })

    print("[sysload] identified, publishing every 30 s", flush=True)
    while True:
        with open("/proc/loadavg") as f:
            parts = f.read().split()
        send(sock, {
            "v": 1,
            "type": "event",
            "channel": "ext.sysload.load",
            "payload": {
                "load1":  float(parts[0]),
                "load5":  float(parts[1]),
                "load15": float(parts[2]),
            },
        })
        time.sleep(30)

if __name__ == "__main__":
    main()
```

### Step 2 — Register the plugin in config

```yaml
# ~/.config/zig-shell/config.yaml
ui_path: /path/to/my-shell

plugins:
  - name: sysload
    binary: python3
    args: ["/path/to/plugins/sysload/sysload.py"]
    channels:
      events: [ext.sysload.load]
    restart_on_exit: true
```

Or in `shell.lua`:

```lua
return {
  ui_path = "/path/to/my-shell",
  plugins = {
    {
      name    = "sysload",
      binary  = "python3",
      args    = { "/path/to/plugins/sysload/sysload.py" },
      channels = { events = { "ext.sysload.load" }, commands = {} },
      restart_on_exit = true,
    },
  },
}
```

### Step 3 — Subscribe in the UI (TypeScript SDK)

```typescript
import { bus } from "@zig-shell/sdk";

bus.subscribe("ext.sysload.load", (payload: unknown) => {
  const { load1, load5, load15 } = payload as {
    load1: number;
    load5: number;
    load15: number;
  };
  updateWidget({ load1, load5, load15 });
});
```

### Plugin protocol reference

The full wire protocol used by every plugin:

```
connect → Unix socket at $ZIG_SHELL_SOCKET
send    → identify envelope  (must be first message)
then    → event / command / subscribe / reply envelopes
```

**Envelope format** (newline-delimited JSON):

```json
{ "v": 1, "type": "<type>", "channel": "<channel>", "payload": { … } }
```

Message types: `identify`, `event`, `command`, `reply`, `subscribe`, `unsubscribe`, `error`.

**Channel naming rules:**

- Lowercase letters, digits, and hyphens only within segments.
- Segments separated by `.`.
- Plugin channels must start with `ext.<plugin-name>.`.
- Optional wildcard suffix `.*` for subscriptions.

**Identify payload:**

```json
{
  "name": "myplugin",
  "min_core_version": 1,
  "channels": {
    "events": ["ext.myplugin.foo"],
    "commands": ["ext.myplugin.doSomething"]
  },
  "subscribe": ["hyprland.activeworkspace"]
}
```

The broker enforces the `ext.<name>.*` namespace at connect time. Channels that do not
match are rejected and the connection is dropped.

---

## Recipe 3 — Expose a command from a plugin

A plugin can also register commands on `ext.<name>.*` channels. The UI (or Lua) sends a
`command` envelope; the plugin receives it, acts, and sends back a `reply`.

```python
#!/usr/bin/env python3
# plugins/notify/notify.py
"""Exposes ext.notify.send — sends a desktop notification via notify-send."""

import json, os, socket, subprocess, sys, threading

SOCKET = os.environ.get("ZIG_SHELL_SOCKET", "/tmp/zig-shell/ipc.sock")

def send(sock, msg):
    sock.sendall((json.dumps(msg, separators=(",", ":")) + "\n").encode())

def handle(sock, line):
    try:
        msg = json.loads(line)
    except json.JSONDecodeError:
        return
    if msg.get("type") != "command":
        return
    if msg.get("channel") != "ext.notify.send":
        return

    payload = msg.get("payload", {})
    summary = payload.get("summary", "")
    body    = payload.get("body", "")
    corr_id = msg.get("id", "0")

    result = subprocess.run(["notify-send", summary, body], capture_output=True)
    send(sock, {
        "v": 1,
        "type": "reply",
        "id": corr_id,
        "channel": "ext.notify.send",
        "payload": { "ok": result.returncode == 0 },
    })

def main():
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(SOCKET)

    send(sock, {
        "v": 1,
        "type": "identify",
        "payload": {
            "name": "notify",
            "min_core_version": 1,
            "channels": {
                "events":   [],
                "commands": ["ext.notify.send"],
            },
            "subscribe": [],
        },
    })

    buf = b""
    while True:
        chunk = sock.recv(4096)
        if not chunk:
            break
        buf += chunk
        while b"\n" in buf:
            line, buf = buf.split(b"\n", 1)
            handle(sock, line.decode())

if __name__ == "__main__":
    main()
```

Register it in config:

```yaml
plugins:
  - name: notify
    binary: python3
    args: ["/path/to/plugins/notify/notify.py"]
    channels:
      commands: [ext.notify.send]
```

Issue the command from Lua:

```lua
-- In shell.lua: send a notification when a specific workspace is activated.
subscribe("hyprland.activeworkspace", function(ev)
  if ev.name == "meeting" then
    command("ext.notify.send", {
      summary = "In meeting",
      body    = "Focus mode on.",
    })
  end
end)
```

Or from the TypeScript UI:

```typescript
import { bus } from "@zig-shell/sdk";

await bus.command("ext.notify.send", { summary: "Hello", body: "from UI" });
```

---

## Recipe 4 — Ship a small plugin (TypeScript types)

Plugins can ship a `.d.ts` file so UI authors get type checking for `ext.*` channels.
Place it alongside the plugin and include it in the `tsconfig.json` path mapping.

```typescript
// plugins/sysload/types.d.ts

declare module "@zig-shell/ext/sysload" {
  export interface SysloadPayload {
    load1: number;
    load5: number;
    load15: number;
  }
}
```

In the UI bundle:

```typescript
/// <reference path="../../plugins/sysload/types.d.ts" />
import type { SysloadPayload } from "@zig-shell/ext/sysload";
import { bus } from "@zig-shell/sdk";

bus.subscribe("ext.sysload.load", (payload: SysloadPayload) => {
  document.getElementById("load")!.textContent = payload.load1.toFixed(2);
});
```

The M11 SDK distribution process will include a convention for installing plugin type
packages so shell authors can import them without manual path references.

---

## Choosing the right surface

| I want to…                                         | Use                                  |
| -------------------------------------------------- | ------------------------------------ |
| Compute config with variables or conditionals      | Lua (`shell.lua`)                    |
| React to an event and issue a command              | Lua `subscribe` + `command`          |
| Add a new data channel (e.g. weather, VPN status)  | Out-of-process plugin                |
| Wrap an external daemon or long-running process    | Out-of-process plugin                |
| Trigger a daemon action from a key bind or script  | `shell-ctl`                          |
| Inspect daemon state from a terminal               | `shell-ctl` + jq                     |
| Add a subsystem service that needs Zig performance | Edit the core (no Lua/plugin needed) |

Lua and plugins are not mutually exclusive. A common pattern: the plugin publishes data
on `ext.<name>.*` channels, and Lua reacts to those events with small coordination logic
(e.g. adjusting config, issuing commands to other channels).
