#pragma once
// PipeWire audio service — opaque C API, safe to @cImport from Zig.
// No PipeWire or SPA types cross this header; all pw_*/spa_* interaction
// stays in pipewire.c.
//
// Threading: PipeWire runs on a pw_thread_loop. All *Fn callbacks are
// marshalled onto the GLib main loop via shell_schedule_idle before firing,
// so they share a thread with the broker and GTK. Zig can call broker.publish()
// directly from any of these callbacks without extra marshalling.
//
// Volume semantics: the C layer exposes raw LINEAR volume (max of channelVolumes).
// The Zig service converts to/from perceptual (cbrt/^3) before publishing or
// writing. Commands pass the cubed perceptual value back to shell_audio_set_volume().

#include <stdint.h>

typedef struct ShellAudioCtx ShellAudioCtx;

// ---------------------------------------------------------------------------
// Callbacks — all fire on the GLib main loop thread.
// ---------------------------------------------------------------------------

// Node added or props changed.
//
//   id         — stable PipeWire node id (uint32).
//   name       — node.name property (e.g. "alsa_output.pci-0000_00_1f.3.analog-stereo").
//   nick       — node.nick or node.description (human-readable label).
//   is_sink    — 1 for Audio/Sink, 0 for Audio/Source.
//   is_stream  — 1 for Stream/Output/Audio or Stream/Input/Audio.
//   volume     — max(channelVolumes), linear [0, ∞). -1.0f if SPA_PARAM_Props not yet received.
//   muted      — 1=muted, 0=unmuted, -1=not yet known.
//
// String args are only valid for the duration of the callback.
typedef void (*ShellAudioNodeFn)(
    uint32_t    id,
    const char *name,
    const char *nick,
    int         is_sink,
    int         is_stream,
    float       volume,
    int         muted,
    void       *user
);

// Node removed from the PipeWire registry.
typedef void (*ShellAudioNodeRemovedFn)(uint32_t id, void *user);

// Default sink or source changed (from the "default" metadata object).
// sink_name / source_name: NULL if unknown. Valid only during the callback.
typedef void (*ShellAudioDefaultFn)(
    const char *sink_name,
    const char *source_name,
    void       *user
);

// ---------------------------------------------------------------------------
// Lifecycle
// ---------------------------------------------------------------------------

// Initialise PipeWire: pw_init, pw_thread_loop_new, pw_context_new, register
// callbacks. Returns NULL on error. Does NOT start the pw_thread_loop.
ShellAudioCtx *shell_audio_init(
    ShellAudioNodeFn        on_node_update,
    ShellAudioNodeRemovedFn on_node_removed,
    ShellAudioDefaultFn     on_default_changed,
    void                   *user
);

// Start the pw_thread_loop and connect to PipeWire core.
// Returns 0 on success, -1 on error.
int shell_audio_start(ShellAudioCtx *ctx);

// Stop the pw_thread_loop and disconnect from PipeWire.
void shell_audio_stop(ShellAudioCtx *ctx);

// Release all resources. Must be called after shell_audio_stop().
void shell_audio_free(ShellAudioCtx *ctx);

// ---------------------------------------------------------------------------
// Commands — thread-safe, may be called from the GLib main loop.
// ---------------------------------------------------------------------------

// Set volume on a node.
//   linear_volume — the cubed perceptual value (visual^3), computed in Zig.
//                   Stored as SPA_PROP_channelVolumes (uniform across channels).
// Returns 0 on success, -1 if node not found or param set failed.
int shell_audio_set_volume(ShellAudioCtx *ctx, uint32_t id, float linear_volume);

// Set mute on a node via SPA_PROP_mute. Returns 0 on success, -1 on error.
int shell_audio_set_mute(ShellAudioCtx *ctx, uint32_t id, int muted);

// Set the default sink (is_source=0) or source (is_source=1) by node name.
// Writes {"name": "<name>"} to the "default.audio.sink" / "default.audio.source"
// key on the PipeWire "default" metadata object.
// Returns 0 on success, -1 on error.
int shell_audio_set_default(ShellAudioCtx *ctx, const char *name, int is_source);
