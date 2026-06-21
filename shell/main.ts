import { IpcClient } from '../sdk/lib/ipc-client.js';

const ipc = IpcClient.create();
await ipc.ready;

// Monitor identity injected by the output manager as a query param:
//   app://local/index.html?monitor=DP-1&role=bar
const params = new URLSearchParams(window.location.search);
const myMonitor = params.get('monitor') ?? '';

// Dev mode indicator — visible only in the browser (mock mode).
const modeEl = document.createElement('span');
modeEl.id = 'ipc-mode';
modeEl.textContent = ipc.isMock ? '[mock]' : '[live]';
document.body.appendChild(modeEl);

// Workspaces widget — shows workspaces for this monitor, active one highlighted.
const barEl = document.createElement('div');
barEl.id = 'workspaces';
document.body.appendChild(barEl);

ipc.subscribe('hyprland.workspaces', ({ workspaces }) => {
  const mine = myMonitor
    ? workspaces.filter((ws) => ws.monitor === myMonitor)
    : workspaces;

  barEl.replaceChildren(
    ...mine.map((ws) => {
      const btn = document.createElement('button');
      btn.textContent = ws.name;
      if (ws.active) btn.classList.add('active');
      btn.addEventListener('click', () => {
        ipc
          .command('hyprland.dispatch', { dispatcher: 'workspace', args: ws.name })
          .catch((err: unknown) => console.warn('[workspaces] dispatch:', err));
      });
      return btn;
    }),
  );
});
