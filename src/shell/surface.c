#include <gtk/gtk.h>
#include <gtk4-layer-shell/gtk4-layer-shell.h>
#include <webkit/webkit.h>
#include <gdk/wayland/gdkwayland.h>
#include <wayland-client.h>

#include "../core/ipc/webkit_transport.h"
#include "output.h"
#include "shell.h"
#include "shell_internal.h"

void shell_set_exclusive_zone(void *handle, int zone) {
    gtk_layer_set_exclusive_zone(GTK_WINDOW(handle), zone);
}

void shell_set_input_region_empty(void *handle) {
    GtkWidget *widget = GTK_WIDGET(handle);
    GdkSurface *gdk_surface = gtk_native_get_surface(GTK_NATIVE(widget));
    if (!gdk_surface) return;
    struct wl_surface *wl_surf = gdk_wayland_surface_get_wl_surface(gdk_surface);
    if (!wl_surf) return;
    GdkDisplay *display = gdk_display_get_default();
    struct wl_compositor *compositor = gdk_wayland_display_get_wl_compositor(display);
    if (!compositor) return;
    struct wl_region *region = wl_compositor_create_region(compositor);
    wl_surface_set_input_region(wl_surf, region);
    wl_region_destroy(region);
    wl_surface_commit(wl_surf);
}

static void on_realize_passthrough(GtkWidget *widget, gpointer user_data) {
    (void)user_data;
    shell_set_input_region_empty(widget);
}

void *shell_create_surface(const ShellSurfaceSpec *spec) {
    GtkApplication *app = shell_get_app();
    if (!app) {
        g_warning("shell_create_surface: called before on_activate");
        return NULL;
    }

    GtkWidget *win_widget = gtk_application_window_new(app);
    GtkWindow *win = GTK_WINDOW(win_widget);

    // Layer shell must be configured before the window is realized.
    gtk_layer_init_for_window(win);
    gtk_layer_set_namespace(win, spec->namespace_name ? spec->namespace_name : "zig-shell");

    GdkMonitor *monitor = shell_monitor_for_id(spec->monitor_id);
    if (monitor)
        gtk_layer_set_monitor(win, monitor);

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

    if (spec->passthrough_input)
        g_signal_connect(win_widget, "realize", G_CALLBACK(on_realize_passthrough), NULL);

    gtk_window_present(win);

    return win_widget;
}

void shell_destroy_surface(void *handle) {
    if (handle)
        gtk_window_destroy(GTK_WINDOW(handle));
}

typedef struct {
    shell_popup_destroy_fn fn;
    void *userdata;
} PopupDestroyData;

static void on_popup_window_destroy(GtkWidget *widget, gpointer user_data) {
    (void)widget;
    PopupDestroyData *data = (PopupDestroyData *)user_data;
    if (data->fn) data->fn(data->userdata);
    g_free(data);
}

void *shell_create_popup(const char *uri, int width, int height, shell_popup_destroy_fn on_destroy, void *userdata) {
    GtkApplication *app = shell_get_app();
    if (!app) {
        g_warning("shell_create_popup: called before on_activate");
        return NULL;
    }

    GtkWidget *win_widget = gtk_application_window_new(app);
    GtkWindow *win = GTK_WINDOW(win_widget);

    gtk_window_set_title(win, "zig-shell popup");

    int w = width  > 0 ? width  : 420;
    int h = height > 0 ? height : 280;
    gtk_window_set_default_size(win, w, h);

    GtkWidget *wv_widget = webkit_web_view_new();
    gtk_widget_set_size_request(wv_widget, w, h);
    WebKitWebView *wv = WEBKIT_WEB_VIEW(wv_widget);

#ifdef ZIG_SHELL_DEV
    WebKitSettings *settings = webkit_web_view_get_settings(wv);
    webkit_settings_set_enable_developer_extras(settings, TRUE);
#endif

    shell_ipc_install(wv);
    webkit_web_view_load_uri(wv, uri ? uri : "app://local/popup.html");

    gtk_window_set_child(win, wv_widget);

    if (on_destroy) {
        PopupDestroyData *data = g_malloc(sizeof(PopupDestroyData));
        data->fn = on_destroy;
        data->userdata = userdata;
        g_signal_connect(win_widget, "destroy", G_CALLBACK(on_popup_window_destroy), data);
    }

    gtk_window_present(win);
    return win_widget;
}

void shell_focus_window(void *handle) {
    if (handle)
        gtk_window_present(GTK_WINDOW(handle));
}
