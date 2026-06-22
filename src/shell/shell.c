#include <gtk/gtk.h>

#include "../core/assets/webkit_scheme.h"
#include "../core/log/glib_log.h"
#include "../services/wayland/wayland.h"
#include "../services/session_lock/session_lock.h"
#include "shell.h"
#include "shell_internal.h"

static GtkApplication *shell_app = NULL;

GtkApplication *shell_get_app(void) {
    return shell_app;
}

void shell_set_app(GtkApplication *app) {
    shell_app = app;
}

static void on_activate(GtkApplication *app, gpointer data) {
    (void)data;
    shell_set_app(app);

    // Hold a reference on the application so GTK does not exit when surfaces are
    // transiently destroyed (e.g. during GDK monitor list refresh on startup).
    // zig-shell is a long-lived daemon; it never calls g_application_release.
    g_application_hold(G_APPLICATION(app));

    shell_asset_install();
    shell_output_manager_init();
    shell_wayland_on_activate(NULL, NULL);
    shell_session_lock_init("app://local/lock.html");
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
