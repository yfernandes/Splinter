# Build your first bar

This guide builds the smallest useful zig-shell bar: a Web UI bundle that subscribes to
Hyprland workspace events, shows audio state, and sends a Hyprland command when clicked.

## 1. Create a shell directory

```sh
mkdir -p ~/my-zig-shell
cd ~/my-zig-shell
```

Create `index.html`:

```html
<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>my zig-shell bar</title>
    <script type="module" src="./main.js"></script>
    <style>
      body {
        margin: 0;
        font: 13px system-ui, sans-serif;
        color: #f4f4f5;
        background: #18181b;
      }

      main {
        height: 40px;
        display: flex;
        align-items: center;
        gap: 10px;
        padding: 0 12px;
      }

      button {
        color: inherit;
        background: #27272a;
        border: 1px solid #3f3f46;
        padding: 4px 8px;
      }

      button.active {
        background: #0f766e;
        border-color: #14b8a6;
      }
    </style>
  </head>
  <body>
    <main id="bar"></main>
  </body>
</html>
```

## 2. Write the UI

The SDK in this repository is plain TypeScript/JavaScript. The release process publishes a
versioned SDK tarball that contains `sdk/lib` plus typed fixtures. Until a registry package
exists, download the SDK tarball from the matching GitHub release or create it locally with
`zig build sdk-dist`, then copy or vendor it into your bundle.

For a local experiment, create `main.js` and adjust the import path to wherever your
bundle exposes the SDK:

```js
import { IpcClient } from "./sdk/lib/ipc-client.js";

const ipc = IpcClient.create();
await ipc.ready;

const bar = document.querySelector("#bar");
let workspaces = [];
let activeWorkspace = null;
let audio = null;

function render() {
  bar.replaceChildren();

  for (const ws of workspaces) {
    const button = document.createElement("button");
    button.textContent = ws.name;
    button.className = activeWorkspace?.id === ws.id ? "active" : "";
    button.addEventListener("click", () => {
      void ipc.command("hyprland.dispatch", {
        dispatcher: "workspace",
        args: ws.name,
      });
    });
    bar.append(button);
  }

  const spacer = document.createElement("span");
  spacer.style.flex = "1";
  bar.append(spacer);

  const volume = document.createElement("span");
  volume.textContent = audio
    ? `${audio.muted ? "muted" : "vol"} ${audio.volume}%`
    : "audio ...";
  bar.append(volume);
}

ipc.subscribe("hyprland.workspaces", (payload) => {
  workspaces = payload.workspaces;
  render();
});

ipc.subscribe("hyprland.activeworkspace", (payload) => {
  activeWorkspace = payload;
  render();
});

ipc.subscribe("audio.sink.default", (payload) => {
  audio = payload;
  render();
});

render();
```

If you compile from TypeScript, import `IpcClient`, `EventPayloads`, and command helpers
from `sdk/lib/ipc-client.ts` and `sdk/lib/ipc-types.ts`. The generated types make channel
typos and payload-shape mistakes fail at build time.

## 3. Point zig-shell at it

Create `~/.config/zig-shell/config.yaml`:

```yaml
ui_path: /home/user/my-zig-shell
log_level: info

surfaces:
  - name: bar
    entry: index.html
    layer: top
    anchor_left: true
    anchor_right: true
    anchor_top: false
    anchor_bottom: true
    height: 40
    exclusive_zone: 40
```

Adjust `ui_path` to your real directory. See `docs/config-reference.md` for every config
field and default.

## 4. Build and run

From the zig-shell repository:

```sh
zig build
zig-out/bin/zig-shell
```

For the in-repo reference bundle, run:

```sh
zig build shell
zig build run -Ddev=true
```

`zig build run` starts a persistent layer-shell surface, so use it when you are ready to
launch the bar in a live Wayland compositor.

## 5. Find more channels

Use `docs/ipc-reference.md` as the public bus API. It is generated from
`src/core/ipc/schema.zig` and includes each built-in event channel, command, owner, request
shape, and reply shape.

Useful starting points:

| Need | Channel or command |
| --- | --- |
| Workspaces | `hyprland.workspaces`, `hyprland.activeworkspace` |
| Switch workspace | `hyprland.dispatch` |
| Volume state | `audio.sink.default`, `audio.sinks` |
| Battery | `power.battery` |
| Network | `network.state`, `network.wifi.aps` |
| Notifications | `notifications.posted`, `notifications.close` |

## Related

- `docs/config-reference.md`
- `docs/ipc-reference.md`
- `sdk/README.md`
- `shell/README.md`
