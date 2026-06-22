#pragma once

#include <webkit/webkit.h>

// Internal WebKit transport API. This header may mention WebKit types because
// Zig never imports it; the public translate-c-safe surface stays in shell.h.
void shell_ipc_install(WebKitWebView *webview);
