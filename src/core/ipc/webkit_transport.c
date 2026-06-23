#include <webkit/webkit.h>

#include "webkit_transport.h"
#include "shell.h"

static shell_inbound_fn shell_inbound_handler = NULL;
static void *shell_inbound_user = NULL;

// All active WebViews share the same IPC broker — broadcast outbound, any can send inbound.
#define SHELL_MAX_WEBVIEWS 32
static WebKitWebView *shell_webviews[SHELL_MAX_WEBVIEWS];
static int            shell_webview_count = 0;

void shell_set_inbound_handler(shell_inbound_fn fn, void *user) {
    shell_inbound_handler = fn;
    shell_inbound_user    = user;
}

static void on_script_message(
    WebKitUserContentManager *manager,
    JSCValue *value,
    gpointer user_data
) {
    (void)manager;
    (void)user_data;

    if (shell_inbound_handler == NULL) return;
    if (!jsc_value_is_string(value)) {
        g_warning("WebKit IPC message ignored: expected a string");
        return;
    }

    char *json = jsc_value_to_string(value);
    if (json != NULL) {
        shell_inbound_handler(json, shell_inbound_user);
        g_free(json);
    }
}

static void on_post_to_webview_finished(
    GObject *object,
    GAsyncResult *result,
    gpointer user_data
) {
    (void)user_data;

    GError *error = NULL;
    JSCValue *value = webkit_web_view_call_async_javascript_function_finish(
        WEBKIT_WEB_VIEW(object),
        result,
        &error
    );
    if (value == NULL) {
        if (error != NULL) {
            g_warning("WebKit IPC outbound dispatch failed: %s", error->message);
            g_error_free(error);
        }
        return;
    }

    g_object_unref(value);
}

static void post_to_one(WebKitWebView *wv, const char *json) {
    GVariantDict dict;
    g_variant_dict_init(&dict, NULL);
    g_variant_dict_insert(&dict, "json", "s", json);
    GVariant *arguments = g_variant_dict_end(&dict);

    webkit_web_view_call_async_javascript_function(
        wv,
        "if (typeof window.__zigShellInbound === 'function') {"
        "  window.__zigShellInbound(json);"
        "} else {"
        "  (window.__zigShellQueue = window.__zigShellQueue || []).push(json);"
        "}",
        -1,
        arguments,
        NULL,
        "zig-shell://ipc",
        NULL,
        on_post_to_webview_finished,
        NULL
    );

    g_variant_unref(arguments);
}

void shell_post_to_webview(const char *json) {
    if (json == NULL) return;
    for (int i = 0; i < shell_webview_count; i++) {
        post_to_one(shell_webviews[i], json);
    }
}

static gboolean idle_reload(gpointer data) {
    (void)data;
    for (int i = 0; i < shell_webview_count; i++) {
        webkit_web_view_reload(shell_webviews[i]);
    }
    return G_SOURCE_REMOVE;
}

void shell_schedule_reload(void) {
    g_idle_add(idle_reload, NULL);
}

void shell_ipc_uninstall(WebKitWebView *wv) {
    for (int i = 0; i < shell_webview_count; i++) {
        if (shell_webviews[i] == wv) {
            for (int j = i; j < shell_webview_count - 1; j++)
                shell_webviews[j] = shell_webviews[j + 1];
            shell_webview_count--;
            return;
        }
    }
}

void shell_ipc_install(WebKitWebView *webview) {
    if (shell_webview_count >= SHELL_MAX_WEBVIEWS) {
        g_warning("shell_ipc_install: too many WebViews; IPC not installed on this surface");
        return;
    }
    shell_webviews[shell_webview_count++] = webview;

    WebKitUserContentManager *manager = webkit_web_view_get_user_content_manager(webview);
    WebKitUserScript *script = webkit_user_script_new(
        "window.__zigShellQueue = window.__zigShellQueue || [];"
        "window.__zigShellInbound = window.__zigShellInbound || function(json) {"
        "  window.__zigShellQueue.push(json);"
        "};",
        WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
        WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START,
        NULL,
        NULL
    );
    webkit_user_content_manager_add_script(manager, script);
    webkit_user_script_unref(script);

    g_signal_connect(
        manager,
        "script-message-received::core",
        G_CALLBACK(on_script_message),
        NULL
    );
    if (!webkit_user_content_manager_register_script_message_handler(manager, "core", NULL)) {
        g_warning("WebKit IPC message handler 'core' was already registered");
    }
}
