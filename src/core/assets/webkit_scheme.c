#include <webkit/webkit.h>

#include "webkit_scheme.h"
#include "shell.h"

static char *g_bundle_root = NULL;

void shell_set_bundle_root(const char *path) {
    g_free(g_bundle_root);
    g_bundle_root = path ? g_strdup(path) : NULL;
}

static const char *ERROR_NO_BUNDLE =
    "<!doctype html><html><head><meta charset=utf-8></head><body>"
    "<h2>zig-shell: no UI bundle configured</h2>"
    "<p>Pass <code>--ui-path</code> or set <code>ui_path</code> in your config.</p>"
    "</body></html>";

static const char *ERROR_NOT_FOUND =
    "<!doctype html><html><head><meta charset=utf-8></head><body>"
    "<h2>404 — asset not found</h2>"
    "</body></html>";

static void finish_with_html(WebKitURISchemeRequest *request, const char *html) {
    gsize len = (gsize)strlen(html);
    GInputStream *stream = g_memory_input_stream_new_from_data(html, (gssize)len, NULL);
    webkit_uri_scheme_request_finish(request, stream, (gint64)len, "text/html; charset=utf-8");
    g_object_unref(stream);
}

static void on_app_request(WebKitURISchemeRequest *request, gpointer user_data) {
    (void)user_data;

    if (g_bundle_root == NULL) {
        finish_with_html(request, ERROR_NO_BUNDLE);
        return;
    }

    const char *path = webkit_uri_scheme_request_get_path(request);

    char *bytes = NULL;
    size_t len = 0;
    const char *mime = NULL;

    if (zig_shell_resolve_asset(g_bundle_root, path, &bytes, &len, &mime) != 0) {
        finish_with_html(request, ERROR_NOT_FOUND);
        return;
    }

    // Copy into a GLib-managed GBytes, then release Zig's page_allocator buffer.
    // (Do not call libc free() on a page_allocator allocation.)
    GBytes *gbytes = g_bytes_new(bytes, (gsize)len);
    zig_shell_free_asset((unsigned char *)bytes, len);

    GInputStream *stream = g_memory_input_stream_new_from_bytes(gbytes);
    g_bytes_unref(gbytes);
    webkit_uri_scheme_request_finish(request, stream, (gint64)len, mime);
    g_object_unref(stream);
}

void shell_asset_install(void) {
    webkit_web_context_register_uri_scheme(
        webkit_web_context_get_default(),
        "app",
        on_app_request,
        NULL,
        NULL
    );
}
