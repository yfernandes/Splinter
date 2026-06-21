#include <gtk/gtk.h>
#include <gtk4-layer-shell/gtk4-layer-shell.h>
#include <webkit/webkit.h>

#include "asset.h"
#include "ipc.h"
#include "log.h"
#include "shell.h"

static void on_activate(GtkApplication *app, gpointer data) {
    (void)data;

    GtkWidget *win_widget = gtk_application_window_new(app);
    GtkWindow *win = GTK_WINDOW(win_widget);

    // Layer shell must be configured before the window is realized.
    gtk_layer_init_for_window(win);
    gtk_layer_set_namespace(win, "zig-shell");

    // TOP layer: bar stays visible above tiled windows.
    gtk_layer_set_layer(win, GTK_LAYER_SHELL_LAYER_TOP);

    // Stretch full-width along the bottom edge.
    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_LEFT,   TRUE);
    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_RIGHT,  TRUE);
    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);

    // Reserve 40 px so tiled windows don't overlap the bar.
    gtk_layer_set_exclusive_zone(win, 40);

    gtk_layer_set_keyboard_mode(win, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);

    // gtk4-layer-shell v1 controls layer-surface size through the window's
    // default size. Use a tiny positive width until the compositor stretches
    // the surface between the left and right anchors.
    gtk_window_set_default_size(win, 1, 40);

    // Register the app:// URI scheme before creating the WebView.
    shell_asset_install();

    // WebKitWebView (webkitgtk-6.0, GTK4-based).
    GtkWidget *wv_widget = webkit_web_view_new();
    gtk_widget_set_size_request(wv_widget, 1, 40);
    WebKitWebView *wv = WEBKIT_WEB_VIEW(wv_widget);

#ifdef ZIG_SHELL_DEV
    WebKitSettings *settings = webkit_web_view_get_settings(wv);
    webkit_settings_set_enable_developer_extras(settings, TRUE);
    g_info("dev mode: WebKit developer extras enabled (right-click → Inspect Element)");
#endif

    shell_ipc_install(wv);
    webkit_web_view_load_uri(wv, "app://local/index.html");

    gtk_window_set_child(win, wv_widget);
    gtk_window_present(win);
}

void shell_run(void) {
    shell_log_install();

    GtkApplication *app = gtk_application_new(
        "dev.zig-shell",
        G_APPLICATION_DEFAULT_FLAGS
    );
    g_signal_connect(app, "activate", G_CALLBACK(on_activate), NULL);
    g_application_run(G_APPLICATION(app), 0, NULL);
    g_object_unref(app);
}
