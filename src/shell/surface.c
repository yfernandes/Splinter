#include <gtk/gtk.h>
#include <gtk4-layer-shell/gtk4-layer-shell.h>
#include <webkit/webkit.h>
#include <gdk/wayland/gdkwayland.h>
#include <wayland-client.h>

#include "../core/ipc/webkit_transport.h"
#include "output.h"
#include "shell.h"
#include "shell_internal.h"

static void install_transparent_surface_css(void) {
    static gboolean installed = FALSE;
    if (installed) return;

    GtkCssProvider *provider = gtk_css_provider_new();
    gtk_css_provider_load_from_string(
        provider,
        "window.zig-shell-transparent-surface,"
        "window.zig-shell-transparent-surface > * ,"
        "webview.zig-shell-transparent-surface,"
        "webkitwebview.zig-shell-transparent-surface,"
        ".zig-shell-transparent-surface {"
        "  background: transparent;"
        "  background-color: transparent;"
        "}"
    );

    gtk_style_context_add_provider_for_display(
        gdk_display_get_default(),
        GTK_STYLE_PROVIDER(provider),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION
    );
    g_object_unref(provider);
    installed = TRUE;
}

static void apply_low_memory_webkit_context(void) {
    static gboolean applied = FALSE;
    if (applied) return;

    webkit_web_context_set_cache_model(
        webkit_web_context_get_default(),
        WEBKIT_CACHE_MODEL_DOCUMENT_VIEWER
    );
    applied = TRUE;
}

static void apply_low_memory_webkit_settings(WebKitSettings *settings) {
    webkit_settings_set_enable_page_cache(settings, FALSE);
    webkit_settings_set_enable_webaudio(settings, FALSE);
    webkit_settings_set_enable_media(settings, FALSE);
    webkit_settings_set_enable_media_stream(settings, FALSE);
    webkit_settings_set_enable_mediasource(settings, FALSE);
    webkit_settings_set_enable_encrypted_media(settings, FALSE);
    webkit_settings_set_enable_media_capabilities(settings, FALSE);
    webkit_settings_set_enable_webrtc(settings, FALSE);
}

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

void shell_set_input_region_rect(void *handle, int x, int y, int width, int height) {
    if (width <= 0 || height <= 0) return;
    GtkWidget *widget = GTK_WIDGET(handle);
    GdkSurface *gdk_surface = gtk_native_get_surface(GTK_NATIVE(widget));
    if (!gdk_surface) return;
    struct wl_surface *wl_surf = gdk_wayland_surface_get_wl_surface(gdk_surface);
    if (!wl_surf) return;
    GdkDisplay *display = gdk_display_get_default();
    struct wl_compositor *compositor = gdk_wayland_display_get_wl_compositor(display);
    if (!compositor) return;
    struct wl_region *region = wl_compositor_create_region(compositor);
    wl_region_add(region, x, y, width, height);
    wl_surface_set_input_region(wl_surf, region);
    wl_region_destroy(region);
    wl_surface_commit(wl_surf);
}

static void on_realize_passthrough(GtkWidget *widget, gpointer user_data) {
    (void)user_data;
    shell_set_input_region_empty(widget);
}

static void on_realize_input_rect(GtkWidget *widget, gpointer user_data) {
    const ShellSurfaceSpec *spec = (const ShellSurfaceSpec *)user_data;
    shell_set_input_region_rect(
        widget,
        spec->input_region_x,
        spec->input_region_y,
        spec->input_region_width,
        spec->input_region_height
    );
    g_free(user_data);
}

void *shell_create_strut(int edge, int pixels, int monitor_id) {
    GtkApplication *app = shell_get_app();
    if (!app || pixels <= 0) return NULL;

    GtkWidget *win_widget = gtk_application_window_new(app);
    GtkWindow  *win = GTK_WINDOW(win_widget);

    install_transparent_surface_css();
    gtk_widget_add_css_class(win_widget, "zig-shell-transparent-surface");

    gtk_layer_init_for_window(win);
    gtk_layer_set_namespace(win, "zig-shell-strut");
    gtk_layer_set_layer(win, GTK_LAYER_SHELL_LAYER_TOP);
    gtk_layer_set_keyboard_mode(win, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);

    GdkMonitor *monitor = shell_monitor_for_id(monitor_id);
    if (monitor) gtk_layer_set_monitor(win, monitor);

    // Anchor to three edges to form the reservation; set the fixed dimension
    // to `pixels`, the spanning dimension to 1 (compositor stretches it).
    switch (edge) {
        case 0: // left
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_LEFT,   TRUE);
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_TOP,    TRUE);
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
            gtk_window_set_default_size(win, pixels, 1);
            break;
        case 1: // right
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_RIGHT,  TRUE);
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_TOP,    TRUE);
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
            gtk_window_set_default_size(win, pixels, 1);
            break;
        case 2: // top
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_TOP,    TRUE);
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_LEFT,   TRUE);
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_RIGHT,  TRUE);
            gtk_window_set_default_size(win, 1, pixels);
            break;
        case 3: // bottom
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_LEFT,   TRUE);
            gtk_layer_set_anchor(win, GTK_LAYER_SHELL_EDGE_RIGHT,  TRUE);
            gtk_window_set_default_size(win, 1, pixels);
            break;
        default:
            gtk_window_destroy(win);
            return NULL;
    }

    gtk_layer_set_exclusive_zone(win, pixels);

    // No input — the strut is invisible and must never eat pointer events.
    g_signal_connect(win_widget, "realize", G_CALLBACK(on_realize_passthrough), NULL);

    gtk_window_present(win);
    return win;
}

void shell_destroy_strut(void *handle) {
    if (handle) gtk_window_destroy(GTK_WINDOW(handle));
}

void *shell_create_surface(const ShellSurfaceSpec *spec) {
    GtkApplication *app = shell_get_app();
    if (!app) {
        g_warning("shell_create_surface: called before on_activate");
        return NULL;
    }

    GtkWidget *win_widget = gtk_application_window_new(app);
    GtkWindow *win = GTK_WINDOW(win_widget);
    if (spec->low_memory_webkit)
        apply_low_memory_webkit_context();

    if (spec->transparent_surface) {
        install_transparent_surface_css();
        gtk_widget_add_css_class(win_widget, "zig-shell-transparent-surface");
    }

    // Layer shell must be configured before the window is realized.
    gtk_layer_init_for_window(win);
    gtk_layer_set_namespace(win, spec->namespace_name ? spec->namespace_name : "zig-shell");

    GdkMonitor *monitor = shell_monitor_for_id(spec->monitor_id);
    if (monitor) {
        gtk_layer_set_monitor(win, monitor);
    } else {
        g_info("surface '%s': no explicit monitor set; compositor chooses output",
               spec->namespace_name ? spec->namespace_name : "?");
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

    GtkWidget *wv_widget = webkit_web_view_new();
    gtk_widget_set_size_request(wv_widget, w, h);
    WebKitWebView *wv = WEBKIT_WEB_VIEW(wv_widget);
    if (spec->transparent_surface) {
        GdkRGBA transparent = { 0.0, 0.0, 0.0, 0.0 };
        gtk_widget_add_css_class(wv_widget, "zig-shell-transparent-surface");
        webkit_web_view_set_background_color(wv, &transparent);
    }
    if (spec->low_memory_webkit)
        apply_low_memory_webkit_settings(webkit_web_view_get_settings(wv));

#ifdef ZIG_SHELL_DEV
    WebKitSettings *settings = webkit_web_view_get_settings(wv);
    webkit_settings_set_enable_developer_extras(settings, TRUE);
    g_info("dev mode: WebKit developer extras enabled on surface '%s'",
           spec->namespace_name ? spec->namespace_name : "?");
#endif

    shell_ipc_install(wv);
    webkit_web_view_load_uri(wv, spec->entry_uri ? spec->entry_uri : "app://local/index.html");

    gtk_window_set_child(win, wv_widget);

    if (spec->passthrough_input) {
        g_signal_connect(win_widget, "realize", G_CALLBACK(on_realize_passthrough), NULL);
    } else if (spec->input_region_width > 0 && spec->input_region_height > 0) {
        ShellSurfaceSpec *region_spec = g_malloc(sizeof(ShellSurfaceSpec));
        *region_spec = *spec;
        g_signal_connect(win_widget, "realize", G_CALLBACK(on_realize_input_rect), region_spec);
    }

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
