// Mock fixture data for IPC mock mode. Each key is an event channel; values
// are typed by the same generated schema as the real payloads, so fixtures
// can't drift from the wire format.
//
// Add/update entries here as new channels are defined in src/core/ipc/schema.zig.

import type { EventPayloads } from '../lib/ipc-types.js';

export const fixtures: Partial<EventPayloads> = {
  'hyprland.workspaces': {
    workspaces: [
      { id: 1, name: '1', monitor: 'DP-1', windows: 2, active: true },
      { id: 2, name: '2', monitor: 'DP-1', windows: 0, active: false },
      { id: 3, name: '3', monitor: 'DP-1', windows: 1, active: false },
    ],
  },
  'hyprland.activeworkspace': { id: 1, name: '1', monitor: 'DP-1' },
  'hyprland.monitors': {
    monitors: [
      { id: 0, name: 'DP-1', activeWorkspaceId: 1, activeWorkspaceName: '1', focused: true },
    ],
  },
  'audio.sink.default': {
    volume: 50,
    muted: false,
  },
};
