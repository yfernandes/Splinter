import { IpcClient, store } from '../sdk/lib/ipc-client.js';
import type { EventPayloads } from '../sdk/lib/ipc-types.js';

const ipc = IpcClient.create();
await ipc.ready;

// -- DOM refs --
const barLeft = document.getElementById('bar-left')!;
const barClock = document.getElementById('bar-clock')!;
const barRight = document.getElementById('bar-right')!;
const modal = document.getElementById('modal') as HTMLDialogElement;
const modalBody = document.getElementById('modal-body')!;

// Open modal on bar click; workspace buttons stop propagation to avoid triggering it.
document.getElementById('bar')!.addEventListener('click', () => modal.showModal());
// Close via close button or clicking the backdrop.
document.getElementById('modal-close')!.addEventListener('click', () => modal.close());
modal.addEventListener('click', (e) => { if (e.target === modal) modal.close(); });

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
      // Stop propagation so the bar click handler doesn't open the modal.
      btn.addEventListener('click', (e) => {
        e.stopPropagation();
        ipc.command('hyprland.dispatch', { cmd: `hl.dsp.focus({ workspace = "${ws.name}" })` }).catch(() => {});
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

store(ipc, 'system.cpu').on((p) => { cpu = p; renderRight(); renderModal(); });
store(ipc, 'system.memory').on((p) => { memory = p; renderRight(); renderModal(); });

// -- Modal content -- adds battery and network on top of cpu/memory --
let battery: EventPayloads['power.battery'] | undefined;
let networkState: EventPayloads['network.state'] | undefined;
let activeAp: EventPayloads['network.wifi.aps']['accessPoints'][number] | undefined;

store(ipc, 'power.battery').on((p) => { battery = p; renderModal(); });
store(ipc, 'network.state').on((p) => { networkState = p; renderModal(); });
store(ipc, 'network.wifi.aps').on((p) => {
  activeAp = p.accessPoints.find((ap) => ap.active);
  renderModal();
});

function fmtGiB(kb: number): string {
  return `${(kb / 1_048_576).toFixed(1)} GiB`;
}

function fmtDuration(seconds: number): string {
  const h = Math.floor(seconds / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  return h > 0 ? `${h}h ${m}m` : `${m}m`;
}

function renderModal(): void {
  const rows: string[] = [];

  if (cpu) {
    rows.push(`CPU       ${cpu.percent.toFixed(1)}%`);
  }
  if (memory) {
    rows.push(`Memory    ${fmtGiB(memory.used_kb)} / ${fmtGiB(memory.total_kb)}  (${memory.percent.toFixed(1)}%)`);
  }
  if (battery?.present) {
    const pct = battery.percent != null ? `${battery.percent.toFixed(0)}%` : '?';
    const time = battery.timeTo != null ? `  ${fmtDuration(battery.timeTo)} remaining` : '';
    rows.push(`Battery   ${pct}  ${battery.state}${time}`);
  }
  if (networkState) {
    const net = networkState.available
      ? `online${activeAp ? `  ·  ${activeAp.ssid} (${activeAp.strength}%)` : ''}`
      : 'offline';
    rows.push(`Network   ${net}`);
  }

  modalBody.textContent = rows.join('\n') || '—';
}

renderModal();
