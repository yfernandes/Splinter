import { IpcClient, store } from '../sdk/lib/ipc-client.js';
import type { EventPayloads } from '../sdk/lib/ipc-types.js';

const ipc = IpcClient.create();
await ipc.ready;

// Which monitor this bar instance is on — injected via URL query param by the output manager.
const currentMonitor = new URLSearchParams(window.location.search).get('monitor') ?? '';

// -- DOM refs --
const barLeft = document.getElementById('bar-left')!;
const barClock = document.getElementById('bar-clock')!;
const barRight = document.getElementById('bar-right')!;

// Open/close the popup on bar click; workspace buttons stop propagation.
document.getElementById('bar')!.addEventListener('click', () => {
  ipc.command('shell.popup.toggle', {}).catch(() => {});
});

// Hide/show bar toggle.
let barVisible = true;
const bar = document.getElementById('bar')!;
document.getElementById('toggle-btn')!.addEventListener('click', (e) => {
  e.stopPropagation();
  barVisible = !barVisible;
  bar.classList.toggle('hidden', !barVisible);
  ipc.command('shell.surface.set_exclusive_zone', {
    name: 'bar',
    zone: barVisible ? 40 : 0,
  }).catch(() => {});
});

// -- Clock (center region) --
function tick(): void {
  barClock.textContent = new Date().toLocaleTimeString([], {
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hour12: false,
  });
}
tick();
setInterval(tick, 1000);

// -- Workspaces (left region) --
// Show only workspaces assigned to this monitor; highlight the one active on THIS monitor
// (not the globally focused one — each monitor has its own active workspace).
type Workspace = EventPayloads['hyprland.workspaces']['workspaces'][number];

let allWorkspaces: Workspace[] = [];
let monitorActiveWsName = '';

function renderWorkspaces(): void {
  const mine = allWorkspaces.filter((ws) => ws.monitor === currentMonitor);
  barLeft.replaceChildren(
    ...mine.map((ws) => {
      const btn = document.createElement('button');
      btn.className = ws.name === monitorActiveWsName ? 'ws active' : 'ws';
      btn.textContent = ws.name;
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        ipc.command('hyprland.dispatch', { cmd: `hl.dsp.focus({ workspace = ${ws.id} })` }).catch(() => {});
      });
      return btn;
    }),
  );
}

store(ipc, 'hyprland.workspaces').on((p) => {
  allWorkspaces = p.workspaces;
  renderWorkspaces();
});

// hyprland.monitors carries the active workspace per monitor — use that for the highlight
// instead of hyprland.activeworkspace (which only reflects the globally focused monitor).
store(ipc, 'hyprland.monitors').on((p) => {
  const mine = p.monitors.find((m) => m.name === currentMonitor);
  if (mine) monitorActiveWsName = mine.activeWorkspaceName;
  renderWorkspaces();
});

// -- System indicators (right region) -- system.cpu + system.memory channels --
let cpu: EventPayloads['system.cpu'] | undefined;
let memory: EventPayloads['system.memory'] | undefined;

function renderRight(): void {
  const parts: string[] = [];
  if (cpu) parts.push(`cpu ${cpu.percent.toFixed(0)}%`);
  if (memory) parts.push(`mem ${memory.percent.toFixed(0)}%`);
  barRight.textContent = parts.join('  ·  ');
}

store(ipc, 'system.cpu').on((p) => { cpu = p; renderRight(); });
store(ipc, 'system.memory').on((p) => { memory = p; renderRight(); });
