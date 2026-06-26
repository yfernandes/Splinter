# Service Interface Map

This file maps the retired QML `src/lib/services` surface to the current Svelte-side code.

The goal here is **dependency and signature mapping only**. Any syscall-ish or host-integration work stays out of this layer and can be handled later in Zig.

## Already Covered In Svelte

- `Audio.qml` -> `src/lib/modules/bar/services.svelte.ts`, `src/lib/modules/dashboard/services.svelte.ts`
- `Colours.qml` -> `src/lib/theme.svelte.ts`
- `IdleInhibitor.qml` -> `src/lib/modules/utilities/idleInhibitor.svelte.ts`
- `NetworkUsage.qml` -> `src/lib/modules/dashboard/services.svelte.ts`
- `Players.qml` -> `src/lib/modules/dashboard/services.svelte.ts`
- `Recorder.qml` -> `src/lib/modules/utilities/recorder.svelte.ts`
- `Visibilities.qml` -> `src/lib/modules/drawers/types.ts` plus drawer wrapper state
- `Wallpapers.qml` -> `src/lib/modules/launcher/services/Wallpapers.svelte.ts` and `src/lib/modules/nexus/services/wallpaper.svelte.ts`
- `Weather.qml` -> `src/lib/modules/dashboard/services.svelte.ts`
- `NotifData.qml` and `Notifs.qml` -> `src/lib/modules/notifications/*` and `src/lib/modules/sidebar/*`

## Svelte-Covered Service Requirements

These services are already represented by Svelte state, fixtures, or UI-local service modules. The requirements below preserve the retired dependency and callable/property surface after `src/lib/services` is removed.

### Audio.qml

Dependencies:

- `Quickshell.Io`
- `Quickshell.Services.Pipewire`
- `Caelestia`
- `Caelestia.Config`
- `Caelestia.Services`

Required surface:

- State: `sinks`, `sources`, `streams`, `sink`, `source`, `muted`, `volume`, `sourceMuted`, `sourceVolume`, `cava`, `beatTracker`
- `setVolume(newVolume: real): void`
- `incrementVolume(amount: real): void`
- `decrementVolume(amount: real): void`
- `setSourceVolume(newVolume: real): void`
- `incrementSourceVolume(amount: real): void`
- `decrementSourceVolume(amount: real): void`
- `setAudioSink(newSink: PwNode): void`
- `setAudioSource(newSource: PwNode): void`
- `cycleNextAudioOutput(): void`
- `setStreamVolume(stream: PwNode, newVolume: real): void`
- `setStreamMuted(stream: PwNode, muted: bool): void`
- `getStreamVolume(stream: PwNode): real`
- `getStreamMuted(stream: PwNode): bool`
- `getStreamName(stream: PwNode): string`
- IPC `audio.cycleOutput(): void`

### Colours.qml

Dependencies:

- `Quickshell.Io`
- `Caelestia`
- `Caelestia.Config`
- `qs.services`
- `qs.utils`

Required surface:

- State: `showPreview`, `scheme`, `flavour`, `light`, `currentLight`, `previewLight`, `palette`, `tPalette`, `current`, `preview`, `transparency`, `wallLuminance`
- Transparency state: `enabled`, `base`, `layers`
- `getLuminance(c: color): real`
- `alterColour(c: color, a: real, layer: int): color`
- `layer(c: color, layer: var): color`
- `on(c: color): color`
- `load(data: string, isPreview: bool): void`
- `setMode(mode: string): void`
- `reloadHyprRules(): void`
- `requestReloadHyprRules(): void`

### IdleInhibitor.qml

Dependencies:

- `Quickshell.Io`
- `Quickshell.Wayland`

Required surface:

- State: `enabled`, `enabledSince`
- IPC `idleInhibitor.isEnabled(): bool`
- IPC `idleInhibitor.toggle(): void`
- IPC `idleInhibitor.enable(): void`
- IPC `idleInhibitor.disable(): void`

### NetworkUsage.qml

Dependencies:

- `Quickshell.Io`
- `Caelestia.Config`
- `Caelestia.Internal`

Required surface:

- State: `refCount`, `downloadSpeed`, `uploadSpeed`, `downloadTotal`, `uploadTotal`, `downloadBuffer`, `uploadBuffer`, `historyLength`
- `formatBytes(bytes: real): var`
- `formatBytesTotal(bytes: real): var`
- `parseNetDev(content: string): var`

### NotifData.qml / Notifs.qml

Dependencies:

- `Quickshell.Io`
- `Quickshell.Services.Notifications`
- `Caelestia`
- `Caelestia.Config`
- `qs.components.misc`
- `qs.services`
- `qs.utils`

Required `NotifData` surface:

- State: `popup`, `closed`, `locks`, `time`, `timeStr`, `notification`, `id`, `summary`, `body`, `appIcon`, `appName`, `image`, `hints`, `expireTimeout`, `urgency`, `resident`, `hasActionIcons`, `actions`, `hasFullscreen`
- `updateTimeStr(): void`
- `maybeTriggerDummyImageLoader(): void`
- `lock(item: Item): void`
- `unlock(item: Item): void`
- `close(): void`

Required `Notifs` surface:

- State: `list`, `notClosed`, `popups`, `dnd`, `loaded`
- `hasFullscreen(): bool`
- `shouldShowPopup(): bool`
- IPC `notifs.clear(): void`
- IPC `notifs.isDndEnabled(): bool`
- IPC `notifs.toggleDnd(): void`
- IPC `notifs.enableDnd(): void`
- IPC `notifs.disableDnd(): void`

### Players.qml

Dependencies:

- `Quickshell.Io`
- `Quickshell.Services.Mpris`
- `Caelestia`
- `Caelestia.Config`
- `qs.components.misc`

Required surface:

- State: `list`, `active`, `manualActive`
- `getIdentity(player: MprisPlayer): string`
- `getArtUrl(player: MprisPlayer): string`
- IPC `mpris.getActive(prop: string): string`
- IPC `mpris.list(): string`
- IPC `mpris.play(): void`
- IPC `mpris.pause(): void`
- IPC `mpris.playPause(): void`
- IPC `mpris.previous(): void`
- IPC `mpris.next(): void`
- IPC `mpris.stop(): void`

### Visibilities.qml

Dependencies:

- `Quickshell`
- `qs.components`
- `qs.services`

Required surface:

- State: `screens`, `bars`
- `load(screen: ShellScreen, visibilities: DrawerVisibilities): void`
- `getForActive(): DrawerVisibilities`

### Wallpapers.qml

Dependencies:

- `Quickshell.Io`
- `Caelestia.Config`
- `Caelestia.Models`
- `qs.services`
- `qs.utils`

Required surface:

- State: `currentNamePath`, `smartArg`, `fallback`, `showPreview`, `current`, `previewPath`, `actualCurrent`, `previewColourLock`, `pendingPreviewClear`
- Searcher configuration: `list`, `key: "relativePath"`, `useFuzzy`, `extraOpts`
- `getCategoryFor(w: FileSystemEntry): string`
- `setRandom(): void`
- `setWallpaper(path: string): void`
- `preview(path: string): void`
- `stopPreview(): void`
- IPC `wallpaper.get(): string`
- IPC `wallpaper.set(path: string): void`
- IPC `wallpaper.list(): string`

### Weather.qml

Dependencies:

- `Caelestia`
- `Caelestia.Config`
- `qs.utils`

Required surface:

- State: `city`, `loc`, `cc`, `forecast`, `hourlyForecast`, `icon`, `description`, `temp`, `feelsLike`, `humidity`, `windSpeed`, `sunrise`, `sunset`, `cachedCities`
- `formatTemp(temp: var): string`
- `reload(): void`
- `fetchCityFromCoords(coords: string): void`
- `fetchCoordsFromCity(cityName: string): void`
- `fetchWeatherData(): void`
- `toFahrenheit(celcius: real): real`
- `getWeatherUrl(): string`
- `getWeatherCondition(code: string): string`

## Shared Utility Ports

- `Strings.qml` -> `src/lib/utils/Strings.svelte.ts`
- `Paths.qml` -> `src/lib/utils/Paths.svelte.ts`
- `Images.qml` -> `src/lib/utils/Images.svelte.ts`
- `Searcher.qml` -> `src/lib/utils/Searcher.svelte.ts`
- `NetworkConnection.qml` -> `src/lib/utils/NetworkConnection.svelte.ts`
- `SysInfo.qml` -> `src/lib/utils/SysInfo.svelte.ts`

## Native-Bound / Zig-Owned Surfaces

### Brightness.qml

Dependencies:

- `Caelestia.Config`
- `qs.components.misc`
- `Hypr`

Callable surface:

- `getMonitorForScreen(screen: ShellScreen): var`
- `getMonitor(query: string): var`
- `increaseBrightness(): void`
- `decreaseBrightness(): void`
- `get(): real`
- `getFor(query: string): real`
- `set(value: string): string`
- `setFor(query: string, value: string): string`
- `setBrightness(value: real): void`
- `initBrightness(): void`

Notes:

- This is the main host-integration service for display brightness.
- The DDC/ASDB/brightnessctl work is intentionally left for Zig/native handling later.

### GameMode.qml

Dependencies:

- `Caelestia`
- `Caelestia.Config`
- `qs.services`

Callable surface:

- `setDynamicConfs(): void`
- `isEnabled(): bool`
- `toggle(): void`
- `enable(): void`
- `disable(): void`

Notes:

- The state toggle is already represented in Svelte via `quickSettings`, but the Hyprland config mutation path is still native-bound.

### Hypr.qml

Dependencies:

- `Quickshell.Hyprland`
- `Caelestia`
- `Caelestia.Config`
- `Caelestia.Internal`
- `qs.components.misc`

Callable surface:

- `dispatch(request: string): void`
- `cycleSpecialWorkspace(direction: string): void`
- `monitorNames(): list<string>`
- `monitorFor(screen: ShellScreen): HyprlandMonitor`
- `reloadDynamicConfs(): void`
- `refreshDevices(): void`
- `listSpecialWorkspaces(): string`

Notes:

- The Svelte port has a mock Hypr state in `src/lib/modules/bar/services.svelte.ts`, but this file is the native shape to preserve for Zig.

### Network.qml

Dependencies:

- `qs.services`

Callable surface:

- `enableWifi(enabled: bool): void`
- `toggleWifi(): void`
- `rescanWifi(): void`
- `connectToNetwork(ssid: string, password: string, bssid: string, callback: var): void`
- `connectToNetworkWithPasswordCheck(ssid: string, isSecure: bool, callback: var, bssid: string): void`
- `disconnectFromNetwork(): void`
- `forgetNetwork(ssid: string): void`
- `syncNetworksFromNmcli(): void`
- `hasSavedProfile(ssid: string): bool`
- `getWifiStatus(): void`
- `getEthernetDevices(): void`
- `connectEthernet(connectionName: string, interfaceName: string): void`
- `disconnectEthernet(connectionName: string): void`
- `updateEthernetDeviceDetails(interfaceName: string): void`
- `updateWirelessDeviceDetails(): void`
- `cidrToSubnetMask(cidr: string): string`

Notes:

- The Svelte-side network state currently lives in module-local mocks.
- The actual connection workflow is syscall-heavy and should stay out of the translation layer.

### Nmcli.qml

Dependencies:

- `Quickshell.Io`

Callable surface:

- `detectPasswordRequired(error: string): bool`
- `parseNetworkOutput(output: string): list<var>`
- `deduplicateNetworks(networks: list<var>): list<var>`
- `isConnectionCommand(command: list<string>): bool`
- `parseDeviceStatusOutput(output: string, filterType: string): list<var>`
- `isConnectedState(state: string): bool`
- `isConnectingState(state: string): bool`
- `connectingSsid(): string`
- `executeCommand(args: list<string>, callback: var): void`
- `getDeviceStatus(callback: var): void`
- `getWirelessInterfaces(callback: var): void`
- `getEthernetInterfaces(callback: var): void`
- `connectEthernet(connectionName: string, interfaceName: string, callback: var): void`
- `disconnectEthernet(connectionName: string, callback: var): void`
- `getAllInterfaces(callback: var): void`
- `isInterfaceConnected(interfaceName: string, callback: var): void`
- `connectToNetworkWithPasswordCheck(ssid: string, isSecure: bool, callback: var, bssid: string): void`
- `connectToNetwork(ssid: string, password: string, bssid: string, callback: var): void`
- `connectWireless(ssid: string, password: string, bssid: string, callback: var, retryCount: int): void`
- `createConnectionWithPassword(ssid: string, bssidUpper: string, password: string, callback: var): void`
- `checkAndDeleteConnection(ssid: string, callback: var): void`
- `activateConnection(connectionName: string, callback: var): void`
- `loadSavedConnections(callback: var): void`
- `parseConnectionList(output: string, callback: var): void`
- `queryNextSsid(callback: var): void`
- `processSsidOutput(output: string): void`
- `hasSavedProfile(ssid: string): bool`
- `forgetNetwork(ssid: string, callback: var): void`
- `disconnect(interfaceName: string, callback: var): void`
- `disconnectFromNetwork(): void`
- `getDeviceDetails(interfaceName: string, callback: var): void`
- `refreshStatus(callback: var): void`
- `bringInterfaceUp(interfaceName: string, callback: var): void`
- `bringInterfaceDown(interfaceName: string, callback: var): void`
- `scanWirelessNetworks(interfaceName: string, callback: var): void`
- `rescanWifi(): void`
- `enableWifi(enabled: bool, callback: var): void`
- `toggleWifi(callback: var): void`
- `getWifiStatus(callback: var): void`
- `getNetworks(callback: var): void`
- `getWirelessSSIDs(interfaceName: string, callback: var): void`
- `handlePasswordRequired(proc: var, error: string, output: string, exitCode: int): bool`
- `checkPendingConnection(): void`
- `cidrToSubnetMask(cidr: string): string`
- `getWirelessDeviceDetails(interfaceName: string, callback: var): void`
- `getEthernetDeviceDetails(interfaceName: string, callback: var): void`
- `parseDeviceDetails(output: string, isEthernet: bool): var`
- `refreshOnConnectionChange(): void`

Notes:

- This is the lowest-level networking surface and the most syscall-heavy one.
- Treat it as a backend interface contract, not something to fully emulate in Svelte.

### VPN.qml

Dependencies:

- `Caelestia`
- `Caelestia.Config`

Callable surface:

- `getBuiltinDefaults(name, iface)`
- `connect(): void`
- `disconnect(): void`
- `toggle(): void`
- `checkStatus(): void`
- `getStatusCommand(): var`
- `parseTailscaleStatus(output: string): var`
- `parseNetBirdStatus(output: string): var`
- `parseWarpStatus(output: string): var`
- `parseWireGuardStatus(output: string): var`
- `parseStatusOutput(output: string): var`
- `extractAuthUrl(text: string): string`
- `createAuthStatus(authUrl: string): var`
- `updateStatus(newStatus: var): void`
- `emitStatusToast(statusObj: var): void`

Notes:

- The provider selection logic is configuration-driven, but the process execution path is native-owned.

### Recorder.qml

Dependencies:

- `Quickshell.Io`

Callable surface:

- `start(extraArgs = []): void`
- `stop(): void`
- `togglePause(): void`

Notes:

- The Svelte side already has a recorder service stub.
- The actual screen capture invocation remains native-owned.

### Screens.qml

Dependencies:

- `Caelestia.Config`

Callable surface:

- `isExcluded(screen: ShellScreen): bool`

Notes:

- This is a thin policy helper, not a UI concern.

### Time.qml

Dependencies:

- `Caelestia.Config`

Callable surface:

- `format(fmt: string): string`

Notes:

- The Svelte components format their own clocks locally.

## Caelestia Plugin C++ Framework Requirements

These requirements come from the retired `src/lib/caelestia-plugin-cpp` plugin tree. They are higher-level runtime/framework capabilities rather than one-for-one QML service files.

### Configuration And Tokens

Source: `Config/*`

Required functionality:

- Hierarchical config objects with default values, change notifications, reset-by-option support, JSON load/save/reload, and sub-object serialization. Individual options support `resetOption(name)`. The base `ConfigObject` emits a batched `propertiesChanged` map signal on every flush cycle.
- A `GlobalConfig` singleton that exposes: `enabled`, `appearance`, `general`, `background`, `bar`, `border`, `dashboard`, `launcher`, `lock`, `nexus`, `notifs`, `osd`, `services`, `session`, `sidebar`, `utilities`, `winfo`, `paths`. Persisted to a JSON file; reloads automatically via a filesystem watcher with debounce and retry. Emits `loaded`, `loadFailed`, `saved`, `saveFailed`, `unknownOption` per screen.
- A `MonitorConfigManager` singleton that owns all per-screen overlay instances and vends them via `configForScreen(screen)` and `tokensForScreen(screen)`.
- A screen override mechanism equivalent to `GlobalConfig.forScreen(screen)` and `TokenConfig.forScreen(screen)` so multi-monitor surfaces can inherit global config or resolve screen-specific config. Per-screen overlays inherit unset keys from the global singleton (`syncFromGlobal`/`resyncFromGlobal`). Some options are globally-scoped only and emit warnings when accessed on an overlay (`CONFIG_GLOBAL_PROPERTY`).
- Attached/inherited config and token access for component trees, including a current `screen` selector and automatic source-change propagation.
- `AppearanceConfig` sub-groups: `rounding` (with a `scale` multiplier), `spacing` (with `scale`), `padding` (with `scale`), `font`, `anim` (with `durations`), `transparency` (enabled, base, layers — all global-only).
- `GeneralConfig` sub-groups: `apps` (terminal, audio, playback, explorer — global-only string lists), `idle` (lockBeforeSleep, inhibitWhenAudio, timeouts list — global-only), `battery` (warnLevels list with level/title/message/icon/critical fields, criticalLevel — global-only). Top-level: `logo`, `showOverFullscreen`, `mediaGifSpeedAdjustment`, `sessionGifSpeed`.
- Design token groups via `TokenConfig`:
  - `AppearanceTokens`: curves (12 named bezier point-lists — emphasized, emphasizedAccel, emphasizedDecel, standard, standardAccel, standardDecel, plus six expressive variants: expressiveFastSpatial, expressiveDefaultSpatial, expressiveSlowSpatial, expressiveFastEffects, expressiveDefaultEffects, expressiveSlowEffects), rounding, spacing, padding, fontSize (small/smaller/normal/larger/large/extraLarge), animDurations (small/normal/large/extraLarge plus the same six expressive duration names above).
  - `SizeTokens`: per-surface size groups for bar, dashboard, launcher, notifs, osd, session, sidebar, utilities, lock, winfo, nexus — each with their own named dimension properties.
- Resolved token facades (not config values, but live derived objects):
  - `AnimTokens`: exposes the 12 curves above as `QEasingCurve` values (not raw bezier points), plus a `durations` sub-object with the 10 duration values scaled by `appearance.anim.durations.scale`.
  - `FontTokens`: exposes `headline`, `title`, `body`, `label`, `mono` (`FontStyle` with large/medium/small QFont + builders), `icon` (`IconFontStyle` with extraLarge/large/medium/small + `size(pt)` builder), `clock` (FontBuilder), `workspaces` (family string).
- Font builder utilities for family, size, weight, italic, stretch, letter spacing, capitalisation, variable axes (including fill, grade, width helpers), scale factor, and final `build()` to QFont.

### Visual Primitive Runtime

Source: `Blobs/*`, `Components/*`, `Internal/*`

Required functionality:

- Morphing rounded-rectangle/blob rendering: `BlobGroup` (smoothing, color, cornerFill, addShape/removeShape, setInvertedRect), `BlobShape` (group, radius, deformMatrix, rawDeformMatrix), `BlobRect` (stiffness, damping, deformScale, per-corner radii, exclude list, excludeCorners list — spring-physics deformation matrix that settles to identity at rest), `BlobInvertedRect` (borderLeft/Right/Top/Bottom — renders the outer cutout of a blob).
- A GPU or canvas shader path capable of Signed Distance Field blending for the blob effect, including smooth-min merging and selective non-merging between excluded shapes. Up to 16 simultaneous rects per group; exclusion pairs tracked via bitmask.
- `LazyListView`: virtualized list with model, delegate, spacing, contentHeight, layoutHeight, contentY, viewport, useCustomViewport, cacheBuffer, estimatedHeight, asynchronous mode, removeDuration, readyDelay, count. Attached type `LazyListViewAttached`: preferredHeight, visibleHeight, ready, adding, removing, trackViewport — used by delegates to declare their own height and transition state. Emits `viewportAdjustNeeded(delta)`.
- `WavyLine`: lineWidth, amplitudeMultiplier, frequency, startX, fullLength, color, waveProgress, pathType (Linear/Arc enum), startAngle, fullAngle, radius, value. Paints a sinusoidal line in linear or arc mode.
- `ButtonRow`: spacing, auto-layout for child items using morph expansion hints.
- `SparklineItem`: line1/line2 (CircularBuffer), line1Color/line2Color, line1FillAlpha/line2FillAlpha, maxValue, slideProgress, historyLength, lineWidth.
- `CircularIndicatorManager`: startFraction, endFraction, rotation, progress, completeEndProgress, duration, completeEndDuration, indeterminateAnimationType (Advance/Retreat enum).
- `LinearIndicatorManager`: activeIndicators (list of `LinearIndicatorSegment` with startFraction/endFraction/gapSize), progress, completeEndProgress, gap, duration, completeEndDuration. Internally drives two simultaneous segments.
- `VisualiserBars`: values (vector of doubles), primaryColor, secondaryColor, rounding, spacing, animationDuration, settled (bool — true once all bars reach target height). `advance(dt)` steps the bar animation by a time delta.
- A reusable `CircularBuffer` primitive: capacity, count, values list, maximum, `push(value)`, `clear()`, `at(index)`.

### Image And File Models

Source: `Images/*`, `Models/*`, `imageanalyser.hpp`, `cutils.hpp`

Required functionality:

- `ImageCacher` singleton: async scale+crop+cache pipeline; `cachePathFor(sourcePath, size, fillMode)` for stable cache keys; `schedule(sourcePath, size, fillMode)` to enqueue work. FillMode enum: Crop, Fit, Stretch.
- `CachingImageProvider`: an `image://cached/...`-equivalent async image provider that wraps `ImageCacher`, one instance per fill mode.
- `IUtils` singleton: `urlForPath(path, fillMode)` — resolves a local image path and a fill mode integer into the provider URL that `CachingImageProvider` will serve.
- `ImageAnalyser`: `source` (file path), `sourceItem` (QQuickItem — grabs a live render), `rescaleSize`, `dominantColour`, `luminance`. `requestUpdate()` forces a refresh. Analysis runs async via a future watcher and produces dominant color + luminance.
- `FileSystemModel`: `path`, `recursive`, `watchChanges`, `showHidden`, `sortReverse`, `filter` (NoFilter/Images/Files/Dirs enum), `nameFilters`, `entries` (QQmlListProperty). Async recursive indexing; filesystem watcher for live updates.
- `FileSystemEntry`: `path`, `relativePath`, `name`, `baseName`, `parentDir`, `suffix`, `size`, `isDir`, `isImage`, `mimeType` (lazy MIME detection).
- `CUtils` singleton: `saveItem(item, path[, rect][, onSaved][, onFailed])` — grabs a QQuickItem snapshot and writes it async; `copyFile(source, target, overwrite)`, `deleteFile(path)`, `toLocalFile(url)`, `clamp(value, min, max)`. Version metadata: `version`, `qtVersion`.

### Desktop And Session Integration

Source: `Internal/hyprextras.*`, `Internal/hyprdevices.*`, `Internal/logindmanager.*`

Required functionality:

- `HyprExtras`: `options` (QVariantHash of current Hyprland options), `devices` (HyprDevices), `usingLua` (bool). Methods: `message(msg)` (single IPC command), `batchMessage(msgs)` (batched dispatch), `applyOptions(options)` (hash of option→value), `refreshOptions()`, `refreshDevices()`. Subscribes to the Hyprland event socket and emits option/device updates on relevant events.
- `HyprDevices`: `keyboards` list of `HyprKeyboard`. Each `HyprKeyboard` has: `lastIpcObject` (raw JSON hash), `address`, `name`, `layout`, `activeKeymap`, `capsLock`, `numLock`, `main`.
- `LogindManager`: signals only — `aboutToSleep`, `resumed`, `lockRequested`, `unlockRequested`. Listens to systemd-logind via DBus. Power actions (suspend, reboot, shutdown, logout) are out of scope for this class; they belong to a higher-level session command surface.

### Application Database

Source: `appdb.*`

Required functionality:

- `AppEntry` wrapper: `entry` (underlying DesktopEntry QObject), `id`, `name`, `comment`, `execString`, `startupClass`, `genericName`, `categories`, `keywords`, `frequency`.
- `AppDb`: `uuid` (stable connection name), `path` (SQLite file path), `entries` (raw DesktopEntry QObjectList from QML, required), `favouriteApps` (string list of wildcard/regex patterns, required), `apps` (sorted QQmlListProperty of AppEntry, output). Method: `incrementFrequency(id)`.
- Favorite-app patterns are converted to anchored regexes (`^name$` with wildcard expansion) and matched at sort time.
- Sorted app list order: favorite first, then by launch frequency descending, then locale-aware name ascending.
- Desktop-entry list updates are debounced (timer-based) before re-syncing the AppEntry cache.
- Persistent launch-frequency storage via SQLite; each `incrementFrequency` call updates the DB record and re-sorts if the order changes.

### HTTP, Calculator, And Toasts

Source: `requests.*`, `qalculator.*`, `toaster.*`

Required functionality:

- `Requests` singleton: `get(url, callback, onError, headers)` — fires an HTTP GET and delivers the response body to a JS callback; optional error callback and headers map. `resetCookies()` clears the cookie jar.
- `Qalculator` singleton: `eval(expr, printExpr)` — synchronous evaluation returning a string result. `evalAsync(expr)` — fires evaluation on a background thread and updates `result` / `rawResult` when done. State: `result`, `rawResult`, `busy`. Protected by a mutex to serialize concurrent calls.
- `Toast`: `title`, `message`, `icon`, `timeout`, `type` (Info/Success/Warning/Error enum), `closed`. Methods: `close()`, `lock(sender)` / `unlock(sender)` — lock/unlock semantics delay final close while UI elements hold the toast. Emits `finishedClose` when truly done.
- `Toaster` singleton: `toasts` list, `toast(title, message, icon, type, timeout)` to enqueue.

### Resource Telemetry Services

Source: `Services/*`

Required functionality:

- `Service` base: ref-counted lifecycle (`ref(sender)` / `unref(sender)`); starts when first ref is added, stops when last is removed.
- `TickingService` base: extends `Service` with a `QTimer`-driven `tick()` loop and an `updateInterval` property.
- `ServiceRef` QML element: holds a `service` pointer and manages one ref/unref pair for the lifetime of the element — lets QML components opt into a service.
- `Cpu` singleton: `name` (cleaned CPU model string), `percentage` (0–100), `temperature` (°C, from sensors). Reads `/proc/stat` on each tick.
- `Gpu` singleton: `type`/`userType`/`autoType` (Auto/None/Nvidia/Generic enum), `name`, `percentage`, `temperature`. NVIDIA path uses `nvidia-smi`; Generic path reads `/sys/class/drm/card*/device/gpu_busy_percent`. Temperature via `sensorslib`.
- `Memory` singleton: `used` (KiB), `total` (KiB), `percentage`. Reads `/proc/meminfo` on each tick.
- `Storage` singleton: `percentage` (aggregate), `disks` (list of `DiskInfo`), `primaryDisk` (auto-selected root disk or manual override via `manualPrimaryDisk`). `DiskInfo`: `mount`, `used`, `total`, `free` (all KiB), `perc`, `hasRoot`.
- `UsageFmt` singleton: `formatKib(kib, total)` returns `FormatResult { value, total, unit }` — scales to KiB/MiB/GiB with appropriate unit string.
- `sensorslib` (internal, not a QML element): `cpuPackageTemp()` and `gpuPciAverageTemp()` — optional sensor reads used by Cpu and Gpu; return `nullopt` if not available.
- `AudioCollector` singleton (internal): PipeWire capture thread with double-buffered PCM chunks (44100 Hz, 512-sample chunks). `readChunk(out, count)` is thread-safe for multiple consumers.
- `AudioProvider`/`AudioProcessor` base pair: `AudioProvider` owns a background `QThread`; `AudioProcessor` implements `process()` and is invoked by a timer on that thread.
- `BeatTracker`: `bpm`, `beat(bpm)` signal. Wraps aubio tempo detection on top of `AudioProvider`.
- `CavaProvider`: `bars` (configurable count), `values` (QVector<double>). Wraps libcava FFT on top of `AudioProvider`.
- `Lyrics` singleton: `lyrics` (QStringList of lyric text lines), `backend` / `preferredBackend` (Auto/Local/LRCLIB/NetEase enum), `lyricCandidates` (list of `LyricCandidate`), `selectedCandidate`, `loading`, `hasLyrics`, `offset`, `trackArtist`, `trackTitle`. Methods: `indexForTime(time)`, `timeForIndex(index)`, `setTrack(artist, title, album, duration)`, `clearTrack()`, `refresh()`. Fetches via Local LRC files → LRCLIB → NetEase with per-backend disk caching. Persists per-track backend preference.
- `LyricCandidate` value type: `backend`, `id`, `title`, `artist`, `album`, `duration`.

### Pure Svelte Replacements

Some C++ plugin capabilities are already mostly represented by browser/Svelte code and can remain framework-local unless native parity is needed:

- Theme and token consumption maps to `src/lib/theme.svelte.ts` and `src/lib/tokens.ts`.
- Toast queue behavior maps to `src/lib/modules/utilities/toasts/toaster.svelte.ts`.
- Launcher app/search/wallpaper-facing facades map to `src/lib/modules/launcher/services/*`.
- Dashboard resource, media, weather, and visualizer facades map to `src/lib/modules/dashboard/services.svelte.ts`.
- Nexus settings facades map to `src/lib/modules/nexus/services/*`.

## Practical Split

- Keep pure formatting, filtering, and state-shaping logic in Svelte.
- Keep process execution, device probing, OS control, session/network actions, high-performance rendering primitives, filesystem watchers, async image processing, and resource telemetry out of the translation layer.
- When the custom framework takes over, wire the native-backed services and plugin-derived framework capabilities to these signatures instead of renaming the surface.
