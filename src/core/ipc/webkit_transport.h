#pragma once

#include <webkit/webkit.h>

// Internal WebKit transport API. This header may mention WebKit types because
// Zig never imports it; the public translate-c-safe surface stays in shell.h.
void shell_ipc_install(WebKitWebView *webview);

// Remove a WebView from the IPC registry.  Call this before the WebView is
// freed (e.g. from a GtkWidget::destroy signal) to prevent dangling-pointer
// use in subsequent shell_post_to_webview calls.
void shell_ipc_uninstall(WebKitWebView *webview);
