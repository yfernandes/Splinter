# Lua config (`shell.lua`)

## Two config paths, one config model

zig-shell loads config from one of two places under `$XDG_CONFIG_HOME/zig-shell/`
(falling back to `~/.config/zig-shell/`):

| File          | When to use                                                                     |
| ------------- | ------------------------------------------------------------------------------- |
| `config.yaml` | Simple, static setup — the recommended default.                                 |
| `shell.lua`   | Dynamic setup: variables, conditionals, YAML fragment composition, event hooks. |

Both files produce the same validated `Config` struct. There is no difference in what
they can express — only in how you express it. If `shell.lua` is present it takes
precedence; the daemon does not read both.

**Reach for YAML first.** Lua earns its keep when you need conditionals, computed values,
or small coordination hooks. For everything else, a `config.yaml` is more readable and
faster to edit.

---

## Config fields

Both YAML and Lua map to the same struct. All fields are optional; defaults are shown.

```yaml
# config.yaml equivalent
ui_path: shell # path to the UI bundle; relative paths resolved from CWD
log_level: info # debug | info | warn | err

surfaces:
  - name: bar
    entry: index.html
    layer: top # background | bottom | top | overlay
    anchor_left: true
    anchor_right: true
    anchor_top: false
    anchor_bottom: true
    width: 0 # 0 = full width
    height: 40
    exclusive_zone: 40
    keyboard_mode: none # none | exclusive | on_demand
    # monitors: [DP-1]        # omit to show on all monitors

plugins: []
```

In Lua, the same shape is a nested table (see examples below).

---

## Writing `shell.lua`

The daemon evaluates `shell.lua` once at startup (and again on reload). The script must
provide config by either **returning a table** or calling **`config(table)`**.

### Pattern A — return a table

```lua
-- ~/.config/zig-shell/shell.lua

local bar_height = 36

return {
  ui_path = os.getenv("HOME") .. "/my-shell",
  log_level = "info",
  surfaces = {
    {
      name = "bar",
      height = bar_height,
      exclusive_zone = bar_height,
      anchor_bottom = true,
      anchor_top    = false,
    },
  },
}
```

### Pattern B — call `config(table)` explicitly

Useful when the script has multiple statements before producing config.

```lua
local function make_surface(height)
  return {
    name           = "bar",
    height         = height,
    exclusive_zone = height,
    anchor_bottom  = true,
  }
end

config({
  ui_path  = "/home/user/my-shell",
  surfaces = { make_surface(36) },
})
```

---

## Composing YAML fragments

`yaml(path)` loads a YAML file through the daemon's own parser and returns it as a Lua
table. Use it to keep declarative sections in YAML and write Lua only where it earns its
keep.

```lua
-- Load a declarative surfaces definition from YAML.
local base = yaml(os.getenv("HOME") .. "/.config/zig-shell/surfaces.yaml")

-- Override height at runtime (e.g. from an env var).
local height = tonumber(os.getenv("BAR_HEIGHT")) or 40
base.surfaces[1].height         = height
base.surfaces[1].exclusive_zone = height

return base
```

The `yaml()` helper uses the same validation rules and error reporting as `config.yaml`.
Do not add a second YAML parser inside your Lua script; that would silently diverge.

---

## Curated Lua API

The daemon injects these globals into every `shell.lua`. The rest of the Lua standard
library is available except `os`, `io`, `package`, and `debug`, which are removed for
safety.

### `config(table)`

Provide daemon config explicitly. Alternative to returning the table from the script.
Only the last call wins if `config()` is called more than once.

```lua
config({ ui_path = "/my-shell", log_level = "warn" })
```

### `yaml(path) → table`

Load a YAML config file through the daemon loader. Returns a table with the same shape
as the config struct. Raises a Lua error if the file cannot be parsed.

```lua
local t = yaml("/etc/zig-shell/base.yaml")
-- t is now a config table; modify and return it.
```

### `state.get(channel) → value`

Read the last broker-published value for a channel. Returns `nil` if no value has been
published yet (e.g. the service has not started). The value is whatever JSON the service
last published, decoded as a Lua table.

```lua
local ws = state.get("hyprland.activeworkspace")
if ws then
  print("active workspace: " .. tostring(ws.id))
end
```

### `subscribe(channel, fn)`

Register a callback invoked each time the broker publishes on `channel`. Callbacks run
on the daemon's main thread. Wildcards (`hyprland.*`) are supported.

```lua
subscribe("hyprland.activeworkspace", function(payload)
  -- payload is a table decoded from the event JSON
  print("switched to workspace " .. tostring(payload.id))
end)
```

Subscriptions are wired after daemon startup; the callback will not fire for events that
arrived before services started.

### `command(channel, args_table) → reply_table`

Dispatch a broker command synchronously. `args_table` must match the command's schema.
Returns the reply as a Lua table, or raises a Lua error on failure.

```lua
local reply = command("hyprland.dispatch", {
  dispatcher = "workspace",
  args       = "3",
})
if not reply.ok then
  print("dispatch failed")
end
```

---

## Declaring plugins in Lua config

Plugins work the same way whether config comes from YAML or Lua. Add a `plugins` array:

```lua
return {
  ui_path = "/my-shell",
  plugins = {
    {
      name             = "hello",
      binary           = "python3",
      args             = { "/path/to/plugins/hello/hello.py" },
      min_core_version = 1,
      channels = {
        events   = { "ext.hello.greeting" },
        commands = {},
      },
      subscribe        = {},
      restart_on_exit  = true,
    },
  },
}
```

---

## Error handling and reload

Errors in `shell.lua` are caught and reported with file and line context, e.g.:

```
lua: shell.lua:12: attempt to index a nil value (global 'state')
```

The daemon either exits or falls back to defaults depending on the config policy; the
behaviour is the same as a malformed `config.yaml`.

To reload config without restarting the daemon, send SIGHUP or use `shell-ctl reload`
(see `docs/shell-ctl.md`). The daemon re-evaluates `shell.lua`, validates the result,
and applies the new config.
