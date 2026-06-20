#pragma once

// Opaque entry point — hides all GTK/GLib types from Zig's translate-c.
// GTK4's headers use _Pragma() inside macro expansions which Zig 0.16's
// translate-c cannot handle; all GTK interaction lives in shell.c.
void shell_run(void);
