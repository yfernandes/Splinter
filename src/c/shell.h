#pragma once

// Opaque entry point — hides all GTK/GLib types from Zig's translate-c.
// GTK4's headers use _Pragma() inside macro expansions which Zig 0.16's
// translate-c cannot handle; all GTK interaction lives in shell.c.
void shell_run(void);

// Implemented by Zig. C/GLib log forwarding calls this narrow ABI instead of
// exposing GTK/GLib headers to Zig.
void zig_shell_log_from_c(int level, const char *scope, const char *message);
