#pragma once
#include <stddef.h>

// Opaque entry point — hides all GTK/GLib types from Zig's translate-c.
// GTK4's headers use _Pragma() inside macro expansions which Zig 0.16's
// translate-c cannot handle; all GTK/GLib/WebKit interaction lives behind
// this header in src/c/*.c.
void shell_run(void);

typedef void (*shell_inbound_fn)(const char *json, void *user);
void shell_set_inbound_handler(shell_inbound_fn fn, void *user);
void shell_post_to_webview(const char *json);

// Set the bundle root path before shell_run(). Called from Zig after config loads.
void shell_set_bundle_root(const char *path);

// Schedule a WebView reload on the GLib main loop. Thread-safe; may be called
// from any thread (e.g. the dev file-watcher thread).
void shell_schedule_reload(void);

// Implemented by Zig. C/GLib log forwarding calls this narrow ABI instead of
// exposing GTK/GLib headers to Zig.
void zig_shell_log_from_c(int level, const char *scope, const char *message);

// Implemented by Zig. Called by C's app:// URI scheme handler.
// Returns 0 on success; *out_bytes is page_allocator-owned — call
// zig_shell_free_asset(ptr, len) to release it, NOT libc free().
// Returns non-zero on error (file not found, path traversal, etc.).
int zig_shell_resolve_asset(
    const char *bundle_root,
    const char *uri_path,
    char **out_bytes,
    size_t *out_len,
    const char **out_mime
);
void zig_shell_free_asset(unsigned char *ptr, size_t len);
