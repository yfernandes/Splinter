import { IpcClient, store } from '../sdk/lib/ipc-client.js';
import type { EventPayloads } from '../sdk/lib/ipc-types.js';

const ipc = IpcClient.create();
await ipc.ready;

const content = document.getElementById('content')!;

let cpu: EventPayloads['system.cpu'] | undefined;
let memory: EventPayloads['system.memory'] | undefined;
let battery: EventPayloads['power.battery'] | undefined;
let networkState: EventPayloads['network.state'] | undefined;

function fmtGiB(kb: number): string {
  return `${(kb / 1_048_576).toFixed(1)} GiB`;
}

function fmtDuration(seconds: number): string {
  const h = Math.floor(seconds / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  return h > 0 ? `${h}h ${m}m` : `${m}m`;
}

function render(): void {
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
    const net = networkState.available ? 'online' : 'offline';
    rows.push(`Network   ${net}`);
  }

  content.textContent = rows.join('\n') || '—';
}

store(ipc, 'system.cpu').on((p) => { cpu = p; render(); });
store(ipc, 'system.memory').on((p) => { memory = p; render(); });
store(ipc, 'power.battery').on((p) => { battery = p; render(); });
store(ipc, 'network.state').on((p) => { networkState = p; render(); });

// Close on Escape.
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') {
    ipc.command('shell.popup.close', {}).catch(() => {});
  }
});

render();
