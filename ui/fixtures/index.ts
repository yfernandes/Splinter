// Mock fixture data for IPC mock mode. Each key is an event channel; values
// are typed by the same generated schema as the real payloads, so fixtures
// can't drift from the wire format.
//
// Add/update entries here as new channels are defined in src/core/ipc/schema.zig.

import type { EventPayloads } from '../lib/ipc-types.js';

export const fixtures: Partial<EventPayloads> = {
  'hyprland.workspaces': {
    id: 1,
    name: '1',
    monitor: 'DP-1',
    active: true,
  },
  'audio.sink.default': {
    volume: 50,
    muted: false,
  },
};
