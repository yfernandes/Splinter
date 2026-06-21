#include <webkit/webkit.h>

#include "ipc.h"
#include "shell.h"

static shell_inbound_fn shell_inbound_handler = NULL;
static void *shell_inbound_user = NULL;
static WebKitWebView *shell_webview = NULL;

void shell_set_inbound_handler(shell_inbound_fn fn, void *user) {
    shell_inbound_handler = fn;
    shell_inbound_user = user;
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
        g_warning("WebKit IPC outbound dispatch failed: %s", error->message);
        g_error_free(error);
        return;
    }

    g_object_unref(value);
}

void shell_post_to_webview(const char *json) {
    if (shell_webview == NULL || json == NULL) return;

    GVariantDict dict;
    g_variant_dict_init(&dict, NULL);
    g_variant_dict_insert(&dict, "json", "s", json);
    GVariant *arguments = g_variant_dict_end(&dict);

    webkit_web_view_call_async_javascript_function(
        shell_webview,
        "window.__zigShellInbound(json);",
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

static gboolean idle_reload(gpointer data) {
    (void)data;
    if (shell_webview != NULL)
        webkit_web_view_reload(shell_webview);
    return G_SOURCE_REMOVE;
}

void shell_schedule_reload(void) {
    g_idle_add(idle_reload, NULL);
}

void shell_ipc_install(WebKitWebView *webview) {
    shell_webview = webview;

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
