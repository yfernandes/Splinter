import { IpcClient, store } from '../sdk/lib/ipc-client.js';
import type { EventPayloads } from '../sdk/lib/ipc-types.js';

const ipc = IpcClient.create();
await ipc.ready;

// -- DOM refs --
const barLeft = document.getElementById('bar-left')!;
const barClock = document.getElementById('bar-clock')!;
const barRight = document.getElementById('bar-right')!;

// Open/close the popup on bar click; workspace buttons stop propagation.
document.getElementById('bar')!.addEventListener('click', () => {
  ipc.command('shell.popup.toggle', {}).catch(() => {});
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

// -- Workspaces (left region) -- hyprland.workspaces + hyprland.activeworkspace channels --
let workspaces: EventPayloads['hyprland.workspaces']['workspaces'] = [];

function renderWorkspaces(): void {
  barLeft.replaceChildren(
    ...workspaces.map((ws) => {
      const btn = document.createElement('button');
      btn.className = ws.active ? 'ws active' : 'ws';
      btn.textContent = ws.name;
      // Stop propagation so the bar click handler doesn't open the popup.
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        ipc.command('hyprland.dispatch', { cmd: `hl.dsp.focus({ workspace = ${ws.id} })` }).catch(() => {});
      });
      return btn;
    }),
  );
}

// hyprland.workspaces carries active flags already; re-render on each update.
store(ipc, 'hyprland.workspaces').on((p) => {
  workspaces = p.workspaces;
  renderWorkspaces();
});

// activeworkspace fires on focus change before a full workspaces update arrives;
// patch the active flag immediately so the highlight doesn't lag.
store(ipc, 'hyprland.activeworkspace').on((p) => {
  workspaces = workspaces.map((ws) => ({ ...ws, active: ws.id === p.id }));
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
