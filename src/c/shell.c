#include <gtk/gtk.h>
#include <gtk4-layer-shell/gtk4-layer-shell.h>
#include <webkit/webkit.h>

#include "asset.h"
#include "ipc.h"
#include "log.h"
#include "shell.h"

static GtkApplication *shell_app = NULL;

// --- Monitor tracking ---
// Stable integer ids assigned to GdkMonitors as they are discovered.
// Ids are never reused within a process lifetime so Zig can hold them safely.

#define SHELL_MAX_MONITORS 32

typedef struct {
    int          in_use;
    GdkMonitor  *monitor;
} MonitorSlot;

static MonitorSlot monitor_slots[SHELL_MAX_MONITORS];
static int         monitor_next_id = 0;

static int alloc_monitor_slot(GdkMonitor *monitor) {
    if (monitor_next_id >= SHELL_MAX_MONITORS) return -1;
    int id = monitor_next_id++;
    monitor_slots[id].in_use  = 1;
    monitor_slots[id].monitor = g_object_ref(monitor);
    return id;
}

static int find_monitor_slot(GdkMonitor *monitor) {
    for (int i = 0; i < monitor_next_id; i++) {
        if (monitor_slots[i].in_use && monitor_slots[i].monitor == monitor)
            return i;
    }
    return -1;
}

static void notify_monitor_added(GdkMonitor *monitor) {
    int id = alloc_monitor_slot(monitor);
    if (id < 0) {
        g_warning("shell: too many monitors; hotplug ignored");
        return;
    }

    const char *connector = gdk_monitor_get_connector(monitor);
    if (!connector) connector = "unknown";

    GdkRectangle geo = {0};
    gdk_monitor_get_geometry(monitor, &geo);

    double scale = (double)gdk_monitor_get_scale_factor(monitor);

    zig_shell_monitor_added(id, connector, geo.x, geo.y, geo.width, geo.height, scale);
}

static void on_monitor_added(GdkDisplay *display, GdkMonitor *monitor, gpointer user_data) {
    (void)display;
    (void)user_data;
    notify_monitor_added(monitor);
}

static void on_monitor_removed(GdkDisplay *display, GdkMonitor *monitor, gpointer user_data) {
    (void)display;
    (void)user_data;

    int id = find_monitor_slot(monitor);
    if (id < 0) {
        g_warning("shell: monitor-removed for untracked monitor");
        return;
    }

    g_object_unref(monitor_slots[id].monitor);
    monitor_slots[id].in_use  = 0;
    monitor_slots[id].monitor = NULL;
    zig_shell_monitor_removed(id);
}

void shell_output_manager_init(void) {
    GdkDisplay *display = gdk_display_get_default();
    if (!display) {
        g_error("shell: no default GDK display");
        return;
    }

    GListModel *monitors = gdk_display_get_monitors(display);
    guint n = g_list_model_get_n_items(monitors);
    for (guint i = 0; i < n; i++) {
        GdkMonitor *mon = GDK_MONITOR(g_list_model_get_item(monitors, i));
        notify_monitor_added(mon);
        g_object_unref(mon); // g_list_model_get_item gives us a ref
    }

    g_signal_connect(display, "monitor-added",   G_CALLBACK(on_monitor_added),   NULL);
    g_signal_connect(display, "monitor-removed", G_CALLBACK(on_monitor_removed), NULL);
}

// --- Surface creation ---

void *shell_create_surface(const ShellSurfaceSpec *spec) {
    if (!shell_app) {
        g_warning("shell_create_surface: called before on_activate");
        return NULL;
    }

    GtkWidget *win_widget = gtk_application_window_new(shell_app);
    GtkWindow *win = GTK_WINDOW(win_widget);

    // Layer shell must be configured before the window is realized.
    gtk_layer_init_for_window(win);
    gtk_layer_set_namespace(win, spec->namespace_name ? spec->namespace_name : "zig-shell");

    // Bind to a specific monitor when requested.
    if (spec->monitor_id >= 0 &&
        spec->monitor_id < SHELL_MAX_MONITORS &&
        monitor_slots[spec->monitor_id].in_use)
    {
        gtk_layer_set_monitor(win, monitor_slots[spec->monitor_id].monitor);
    }

    gtk_layer_set_layer(win, (GtkLayerShellLayer)spec->layer);

    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_LEFT,   spec->anchor_left   ? TRUE : FALSE);
    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_RIGHT,  spec->anchor_right  ? TRUE : FALSE);
    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_TOP,    spec->anchor_top    ? TRUE : FALSE);
    gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_BOTTOM, spec->anchor_bottom ? TRUE : FALSE);

    gtk_layer_set_exclusive_zone(win, spec->exclusive_zone);
    gtk_layer_set_keyboard_mode(win, (GtkLayerShellKeyboardMode)spec->keyboard_mode);

    int w = spec->width  > 0 ? (int)spec->width  : 1;
    int h = spec->height > 0 ? (int)spec->height : 1;
    gtk_window_set_default_size(win, w, h);

    // WebKitWebView (webkitgtk-6.0, GTK4-based).
    GtkWidget *wv_widget = webkit_web_view_new();
    gtk_widget_set_size_request(wv_widget, w, h);
    WebKitWebView *wv = WEBKIT_WEB_VIEW(wv_widget);

#ifdef ZIG_SHELL_DEV
    WebKitSettings *settings = webkit_web_view_get_settings(wv);
    webkit_settings_set_enable_developer_extras(settings, TRUE);
    g_info("dev mode: WebKit developer extras enabled on surface '%s'",
           spec->namespace_name ? spec->namespace_name : "?");
#endif

    shell_ipc_install(wv);
    webkit_web_view_load_uri(wv, spec->entry_uri ? spec->entry_uri : "app://local/index.html");

    gtk_window_set_child(win, wv_widget);
    gtk_window_present(win);

    return win_widget;
}

void shell_destroy_surface(void *handle) {
    if (handle)
        gtk_window_destroy(GTK_WINDOW(handle));
}

// --- App lifecycle ---

static void on_activate(GtkApplication *app, gpointer data) {
    (void)data;
    shell_app = app;

    shell_asset_install();
    // Enumerate monitors and create surfaces via Zig callbacks.
    shell_output_manager_init();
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
