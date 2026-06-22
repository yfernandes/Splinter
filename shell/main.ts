import { IpcClient } from '../sdk/lib/ipc-client.js';
import type {
  ArgsOf,
  CommandChannel,
  EventChannel,
  EventPayloads,
} from '../sdk/lib/ipc-types.js';

const ipc = IpcClient.create();
await ipc.ready;

const params = new URLSearchParams(window.location.search);
const myMonitor = params.get('monitor') ?? '';
const role = params.get('role') ?? 'surface';

const eventCounts = new Map<string, number>();
const latestEvents = new Map<string, string>();

const root = document.createElement('main');
root.id = 'shell-root';
document.body.appendChild(root);

function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  className?: string,
  text?: string,
): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function section(id: string, title: string): HTMLElement {
  const card = el('section', 'panel');
  card.id = id;
  card.append(el('h2', undefined, title));
  const body = el('div', 'panel-body');
  card.append(body);
  root.append(card);
  return body;
}

function meter(value: number, label: string, className = ''): HTMLElement {
  const wrap = el('span', `meter ${className}`.trim());
  const fill = el('span', 'meter-fill');
  fill.style.width = `${Math.max(0, Math.min(100, value))}%`;
  const text = el('span', 'meter-label', label);
  wrap.append(fill, text);
  return wrap;
}

function pill(text: string, className = ''): HTMLElement {
  return el('span', `pill ${className}`.trim(), text);
}

function setBody(id: string, ...children: Node[]): void {
  const body = document.querySelector<HTMLElement>(`#${id} .panel-body`);
  body?.replaceChildren(...children);
}

function row(...children: Node[]): HTMLElement {
  const node = el('div', 'row');
  node.append(...children);
  return node;
}

function button(label: string, onClick: () => void, className = ''): HTMLButtonElement {
  const btn = el('button', `action ${className}`.trim(), label);
  btn.type = 'button';
  btn.addEventListener('click', onClick);
  return btn;
}

async function command<C extends CommandChannel>(
  channel: C,
  payload: ArgsOf<C>,
): Promise<void> {
  try {
    await ipc.command(channel, payload);
    log(`${channel}: ok`);
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    log(`${channel}: ${message}`);
  }
}

function log(message: string): void {
  const now = new Date().toLocaleTimeString([], {
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  });
  const line = `${now} ${message}`;
  latestEvents.set('command', line);
  renderDiagnostics();
}

function subscribe<C extends EventChannel>(
  channel: C,
  render: (payload: EventPayloads[C]) => void,
): void {
  ipc.subscribe(channel, (payload) => {
    eventCounts.set(channel, (eventCounts.get(channel) ?? 0) + 1);
    latestEvents.set(channel, JSON.stringify(payload).slice(0, 96));
    render(payload);
    renderDiagnostics();
  });
}

section('status', 'status');
section('hyprland', 'hyprland');
section('resources', 'resources');
section('power', 'power');
section('audio', 'audio');
section('network', 'network');
section('bluetooth', 'bluetooth');
section('media', 'media');
section('desktop', 'desktop');
section('diag', 'events');

setBody(
  'status',
  pill(ipc.isMock ? 'mock' : 'live', ipc.isMock ? 'warn' : 'ok'),
  pill(role),
  pill(myMonitor || 'all monitors'),
);

let workspaces: EventPayloads['hyprland.workspaces']['workspaces'] = [];
let activeWorkspace: EventPayloads['hyprland.activeworkspace'] | undefined;
let clients: EventPayloads['hyprland.clients']['clients'] = [];
let monitors: EventPayloads['hyprland.monitors']['monitors'] = [];
let activeWindow: EventPayloads['hyprland.activewindow'] | undefined;

function renderHyprland(): void {
  const visibleWorkspaces = myMonitor
    ? workspaces.filter((ws) => ws.monitor === myMonitor)
    : workspaces;
  const workspaceButtons = el('div', 'workspaces');
  workspaceButtons.append(
    ...visibleWorkspaces.map((ws) => {
      const btn = button(
        `${ws.name}${ws.windows ? `:${ws.windows}` : ''}`,
        () => void command('hyprland.dispatch', {
          dispatcher: 'workspace',
          args: ws.name,
        }),
        ws.active ? 'active' : '',
      );
      btn.title = `${ws.monitor} workspace ${ws.name}`;
      return btn;
    }),
  );

  const currentWorkspace = activeWorkspace;
  const matchingClients = currentWorkspace
    ? clients.filter((client) => client.workspaceId === currentWorkspace.id)
    : clients;
  const clientText = matchingClients
    .slice(0, 3)
    .map((client) => `${client.class}:${client.title}`)
    .join(' | ');
  const monitorText = monitors
    .map((monitor) => `${monitor.name}:${monitor.activeWorkspaceName}${monitor.focused ? '*' : ''}`)
    .join(' ');

  setBody(
    'hyprland',
    workspaceButtons,
    row(pill(activeWorkspace ? `ws ${activeWorkspace.name}` : 'no ws'), pill(monitorText || 'no monitors')),
    row(pill(activeWindow ? activeWindow.class : 'no window'), pill(activeWindow?.title ?? '')),
    row(el('span', 'muted', clientText || 'no clients')),
  );
}

subscribe('hyprland.workspaces', (payload) => {
  workspaces = payload.workspaces;
  renderHyprland();
});
subscribe('hyprland.activeworkspace', (payload) => {
  activeWorkspace = payload;
  renderHyprland();
});
subscribe('hyprland.clients', (payload) => {
  clients = payload.clients;
  renderHyprland();
});
subscribe('hyprland.monitors', (payload) => {
  monitors = payload.monitors;
  renderHyprland();
});
subscribe('hyprland.activewindow', (payload) => {
  activeWindow = payload;
  renderHyprland();
});

let cpu: EventPayloads['system.cpu'] | undefined;
let memory: EventPayloads['system.memory'] | undefined;
let disk: EventPayloads['system.disk'] | undefined;
let screenBrightness: EventPayloads['brightness.screen'] | undefined;
let keyboardBrightness: EventPayloads['brightness.keyboard'] | undefined;

function renderResources(): void {
  setBody(
    'resources',
    row(cpu ? meter(cpu.percent, `cpu ${cpu.percent.toFixed(0)}%`) : pill('cpu ...')),
    row(memory ? meter(memory.percent, `mem ${memory.percent.toFixed(0)}%`) : pill('mem ...')),
    row(disk ? meter(disk.percent, `${disk.mountpoint} ${disk.percent.toFixed(0)}%`) : pill('disk ...')),
    row(
      screenBrightness
        ? meter(screenBrightness.value * 100, `scr ${(screenBrightness.value * 100).toFixed(0)}%`)
        : pill('scr ...'),
      keyboardBrightness
        ? meter(keyboardBrightness.value * 100, `kbd ${(keyboardBrightness.value * 100).toFixed(0)}%`)
        : pill('kbd ...'),
      button('35', () => void command('brightness.set', { value: 0.35 })),
      button('85', () => void command('brightness.set', { value: 0.85 })),
    ),
  );
}

subscribe('system.cpu', (payload) => {
  cpu = payload;
  renderResources();
});
subscribe('system.memory', (payload) => {
  memory = payload;
  renderResources();
});
subscribe('system.disk', (payload) => {
  disk = payload;
  renderResources();
});
subscribe('brightness.screen', (payload) => {
  screenBrightness = payload;
  renderResources();
});
subscribe('brightness.keyboard', (payload) => {
  keyboardBrightness = payload;
  renderResources();
});

let battery: EventPayloads['power.battery'] | undefined;
let profile: EventPayloads['power.profile'] | undefined;

function renderPower(): void {
  setBody(
    'power',
    row(
      battery
        ? meter(battery.percent ?? 0, `bat ${battery.present ? `${battery.percent?.toFixed(0) ?? '?'}%` : 'absent'}`)
        : pill('bat ...'),
      pill(battery?.state ?? 'unknown', battery?.onBattery ? 'warn' : 'ok'),
    ),
    row(
      ...(profile?.profiles ?? []).map((item) =>
        button(item.profile, () => void command('power.profile.set', { profile: item.profile }), item.profile === profile?.active ? 'active' : ''),
      ),
    ),
  );
}

subscribe('power.battery', (payload) => {
  battery = payload;
  renderPower();
});
subscribe('power.profile', (payload) => {
  profile = payload;
  renderPower();
});

let sinks: EventPayloads['audio.sinks']['nodes'] = [];
let sources: EventPayloads['audio.sources']['nodes'] = [];
let audioDefault: EventPayloads['audio.default'] | undefined;
let legacySink: EventPayloads['audio.sink.default'] | undefined;

function renderAudio(): void {
  const defaultSink = sinks.find((sink) => sink.name === audioDefault?.sink) ?? sinks[0];
  const defaultSource = sources.find((source) => source.name === audioDefault?.source) ?? sources[0];

  setBody(
    'audio',
    row(
      defaultSink
        ? meter(defaultSink.volume * 100, `${defaultSink.nick} ${(defaultSink.volume * 100).toFixed(0)}%`, defaultSink.muted ? 'warn' : '')
        : legacySink
          ? meter(legacySink.volume, `sink ${legacySink.volume}%`, legacySink.muted ? 'warn' : '')
          : pill('sink ...'),
      defaultSink ? button(defaultSink.muted ? 'unmute' : 'mute', () => void command('audio.setMute', { id: defaultSink.id, muted: !defaultSink.muted })) : pill(''),
    ),
    row(
      ...(defaultSink
        ? [
            button('-5', () => void command('audio.setVolume', { id: defaultSink.id, volume: Math.max(0, defaultSink.volume - 0.05) })),
            button('+5', () => void command('audio.setVolume', { id: defaultSink.id, volume: Math.min(1, defaultSink.volume + 0.05) })),
          ]
        : []),
      defaultSource ? pill(`mic ${defaultSource.nick}${defaultSource.muted ? ' muted' : ''}`) : pill('mic ...'),
    ),
  );
}

subscribe('audio.sinks', (payload) => {
  sinks = payload.nodes;
  renderAudio();
});
subscribe('audio.sources', (payload) => {
  sources = payload.nodes;
  renderAudio();
});
subscribe('audio.default', (payload) => {
  audioDefault = payload;
  renderAudio();
});
subscribe('audio.sink.default', (payload) => {
  legacySink = payload;
  renderAudio();
});

let networkDevices: EventPayloads['network.devices']['devices'] = [];
let accessPoints: EventPayloads['network.wifi.aps']['accessPoints'] = [];
let networkState: EventPayloads['network.state'] | undefined;

function renderNetwork(): void {
  const wifi = networkDevices.find((device) => device.kind === 'wifi') ?? networkDevices[0];
  const activeAp = accessPoints.find((ap) => ap.active) ?? accessPoints[0];

  setBody(
    'network',
    row(
      pill(networkState?.available ? 'available' : 'offline', networkState?.available ? 'ok' : 'warn'),
      wifi ? pill(wifi.interface ?? wifi.kind) : pill('no device'),
      wifi ? button('scan', () => void command('network.scan', { device: wifi.path })) : pill(''),
    ),
    row(
      activeAp ? meter(activeAp.strength, `${activeAp.ssid} ${activeAp.strength}%`) : pill('no aps'),
      wifi && activeAp
        ? button(activeAp.active ? 'disconnect' : 'connect', () =>
            void command(activeAp.active ? 'network.disconnect' : 'network.connect', activeAp.active
              ? { device: wifi.path }
              : { device: wifi.path, accessPoint: activeAp.path, ssid: activeAp.ssid }),
          )
        : pill(''),
    ),
  );
}

subscribe('network.devices', (payload) => {
  networkDevices = payload.devices;
  renderNetwork();
});
subscribe('network.wifi.aps', (payload) => {
  accessPoints = payload.accessPoints;
  renderNetwork();
});
subscribe('network.state', (payload) => {
  networkState = payload;
  renderNetwork();
});

let adapters: EventPayloads['bt.adapters']['adapters'] = [];
let devices: EventPayloads['bt.devices']['devices'] = [];

function renderBluetooth(): void {
  const adapter = adapters[0];
  const device = devices[0];

  setBody(
    'bluetooth',
    row(
      adapter ? pill(adapter.alias ?? adapter.address ?? 'adapter', adapter.powered ? 'ok' : 'warn') : pill('no adapter'),
      adapter ? button(adapter.powered ? 'off' : 'on', () => void command('bt.setPowered', { adapter: adapter.path, powered: !adapter.powered })) : pill(''),
      adapter ? button(adapter.discovering ? 'stop' : 'scan', () => void command('bt.scan', { adapter: adapter.path, enabled: !adapter.discovering })) : pill(''),
    ),
    row(
      device ? pill(`${device.alias ?? device.address}${device.battery == null ? '' : ` ${device.battery.toFixed(0)}%`}`) : pill('no device'),
      device ? button(device.connected ? 'disconnect' : 'connect', () => void command(device.connected ? 'bt.disconnect' : 'bt.connect', { device: device.path })) : pill(''),
    ),
  );
}

subscribe('bt.adapters', (payload) => {
  adapters = payload.adapters;
  renderBluetooth();
});
subscribe('bt.devices', (payload) => {
  devices = payload.devices;
  renderBluetooth();
});

let players: EventPayloads['media.players']['players'] = [];
let activePlayer: EventPayloads['media.active'] | undefined;

function renderMedia(): void {
  const player =
    players.find((item) => item.bus_name === activePlayer?.bus_name) ?? players[0];

  setBody(
    'media',
    row(
      player ? pill(player.playback_status, player.playback_status === 'Playing' ? 'ok' : '') : pill('no player'),
      player ? pill(player.metadata.title ?? player.bus_name) : pill(''),
    ),
    row(
      button('prev', () => void command('media.previous', { bus_name: player?.bus_name ?? null })),
      button('play', () => void command('media.playpause', { bus_name: player?.bus_name ?? null })),
      button('next', () => void command('media.next', { bus_name: player?.bus_name ?? null })),
      button('+30s', () => void command('media.seek', { bus_name: player?.bus_name ?? null, offset_us: 30_000_000 })),
    ),
  );
}

subscribe('media.players', (payload) => {
  players = payload.players;
  renderMedia();
});
subscribe('media.active', (payload) => {
  activePlayer = payload;
  renderMedia();
});

let notification: EventPayloads['notifications.posted'] | undefined;
let notificationClosed: EventPayloads['notifications.closed'] | undefined;
let trayItems: EventPayloads['tray.items']['items'] = [];
let trayMenu: EventPayloads['tray.menu'] | undefined;

function renderDesktop(): void {
  const trayItem = trayItems[0];
  const currentNotification = notification;
  const visibleMenuItems = trayMenu?.items.filter((item) => item.visible).slice(0, 3) ?? [];
  setBody(
    'desktop',
    row(
      currentNotification ? pill(`${currentNotification.appName}: ${currentNotification.summary}`) : pill('no notification'),
      currentNotification ? button('close', () => void command('notifications.close', { id: currentNotification.id })) : pill(''),
      notificationClosed ? pill(`closed ${notificationClosed.reason}`) : pill(''),
    ),
    row(
      trayItem ? button(trayItem.title ?? trayItem.id, () => void command('tray.activate', { id: trayItem.id, x: 0, y: 0, secondary: false })) : pill('no tray'),
      trayItem ? button('menu', () => void command('tray.menu.open', { id: trayItem.id })) : pill(''),
      ...visibleMenuItems.map((item) =>
        button(item.label, () => void command('tray.menu.click', { id: trayMenu?.id ?? '', itemId: item.id }), item.enabled ? '' : 'disabled'),
      ),
    ),
  );
}

subscribe('notifications.posted', (payload) => {
  notification = payload;
  renderDesktop();
});
subscribe('notifications.closed', (payload) => {
  notificationClosed = payload;
  renderDesktop();
});
subscribe('tray.items', (payload) => {
  trayItems = payload.items;
  renderDesktop();
});
subscribe('tray.menu', (payload) => {
  trayMenu = payload;
  renderDesktop();
});

function renderDiagnostics(): void {
  const entries = [...eventCounts.entries()]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([channel, count]) => pill(`${channel}:${count}`));
  const last = [...latestEvents.entries()]
    .slice(-3)
    .map(([channel, payload]) => el('span', 'muted', `${channel} ${payload}`));
  setBody('diag', row(...entries), ...last.map((item) => row(item)));
}

renderHyprland();
renderResources();
renderPower();
renderAudio();
renderNetwork();
renderBluetooth();
renderMedia();
renderDesktop();
renderDiagnostics();
