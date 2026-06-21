import { IpcClient, store } from '../sdk/lib/ipc-client.js';

const ipc = IpcClient.create();
await ipc.ready;

// Mode indicator — visible when developing in the browser.
const modeEl = document.createElement('span');
modeEl.id = 'ipc-mode';
modeEl.textContent = ipc.isMock ? '[mock]' : '[live]';
document.body.appendChild(modeEl);

// Workspaces — subscribe to the hyprland.workspaces channel and render raw data.
// M03-T03 (walking skeleton) will replace this with a proper widget.
const workspacesEl = document.createElement('span');
workspacesEl.id = 'workspaces';
workspacesEl.textContent = '…';
document.body.appendChild(workspacesEl);

const workspaces = store(ipc, 'hyprland.workspaces');
workspaces.on((ws) => {
  workspacesEl.textContent =
    `ws ${ws.name}` + (ws.active ? ' ●' : '') + ` [${ws.monitor}]`;
});
