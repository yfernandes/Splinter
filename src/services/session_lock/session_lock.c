#include "session_lock.h"

#include <gtk/gtk.h>
#include <gtk4-layer-shell/gtk4-layer-shell.h>
#include <gtk4-layer-shell/gtk4-session-lock.h>
#include <webkit/webkit.h>
#include <glib.h>
#include <stdbool.h>

#include "../../core/ipc/webkit_transport.h"

static GtkSessionLockInstance *g_lock = NULL;
static char                   *g_lock_uri = NULL;

// ---------------------------------------------------------------------------
// Window destroy handler — unregisters the WebView from the IPC transport
// before GTK frees it when the compositor tears down the lock surface.
// ---------------------------------------------------------------------------

static void on_lock_window_destroy(GtkWidget *widget, gpointer data) {
    (void)widget;
    WebKitWebView *wv = WEBKIT_WEB_VIEW(data);
    shell_ipc_uninstall(wv);
}

// ---------------------------------------------------------------------------
// GtkSessionLockInstance signal callbacks
// ---------------------------------------------------------------------------

static void on_monitor(GtkSessionLockInstance *lock, GdkMonitor *monitor, gpointer data) {
    (void)data;

    // Window MUST be unrealized when passed to assign_window_to_monitor.
    // Do NOT call gtk_window_present() — the library handles presentation.
    GtkWidget *win_widget = gtk_window_new();
    GtkWindow *win        = GTK_WINDOW(win_widget);

    GtkWidget *wv_widget = webkit_web_view_new();
    WebKitWebView *wv    = WEBKIT_WEB_VIEW(wv_widget);

    shell_ipc_install(wv);
    webkit_web_view_load_uri(wv, g_lock_uri ? g_lock_uri : "app://local/lock.html");

    gtk_window_set_child(win, wv_widget);

    // Unregister the WebView when the library tears down this lock window.
    g_signal_connect(win_widget, "destroy", G_CALLBACK(on_lock_window_destroy), wv_widget);

    gtk_session_lock_instance_assign_window_to_monitor(lock, win, monitor);
}

static void on_locked(GtkSessionLockInstance *lock, gpointer data) {
    (void)lock;
    (void)data;
    g_message("[session-lock] compositor confirmed session locked");
    zig_session_lock_on_locked();
}

static void on_failed(GtkSessionLockInstance *lock, gpointer data) {
    (void)lock;
    (void)data;
    g_warning("[session-lock] compositor rejected session lock");
    zig_session_lock_on_failed();
}

static void on_unlocked(GtkSessionLockInstance *lock, gpointer data) {
    (void)lock;
    (void)data;
    g_message("[session-lock] session unlocked");
    zig_session_lock_on_unlocked();
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

void shell_session_lock_init(const char *lock_uri) {
    if (!gtk_session_lock_is_supported()) {
        g_warning("[session-lock] ext-session-lock-v1 not supported by compositor — session lock unavailable");
        return;
    }

    if (lock_uri) {
        g_free(g_lock_uri);
        g_lock_uri = g_strdup(lock_uri);
    }

    g_lock = gtk_session_lock_instance_new();
    g_signal_connect(g_lock, "monitor",  G_CALLBACK(on_monitor),  NULL);
    g_signal_connect(g_lock, "locked",   G_CALLBACK(on_locked),   NULL);
    g_signal_connect(g_lock, "failed",   G_CALLBACK(on_failed),   NULL);
    g_signal_connect(g_lock, "unlocked", G_CALLBACK(on_unlocked), NULL);

    g_message("[session-lock] session lock ready (lock URI: %s)", g_lock_uri ? g_lock_uri : "(default)");
}

bool shell_session_lock_lock(void) {
    if (!g_lock) {
        g_warning("[session-lock] shell_session_lock_lock: not initialised (compositor may not support ext-session-lock-v1)");
        return false;
    }

    gboolean ok = gtk_session_lock_instance_lock(g_lock);
    if (!ok)
        g_warning("[session-lock] gtk_session_lock_instance_lock returned false (another lock may be active)");

    return ok != FALSE;
}

void shell_session_lock_unlock(void) {
    if (!g_lock) {
        g_warning("[session-lock] shell_session_lock_unlock: not initialised");
        return;
    }
    gtk_session_lock_instance_unlock(g_lock);
}
