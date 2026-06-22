#include <gtk/gtk.h>
#include <string.h>

#include "output.h"
#include "shell.h"

// Stable integer ids assigned to GdkMonitors as they are discovered.
// Ids are never reused within a process lifetime so Zig can hold them safely.

#define SHELL_MAX_MONITORS 32

typedef struct {
    int         in_use;
    GdkMonitor *monitor;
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

// GDK Wayland may replace provisional GdkMonitor objects with new ones after a
// Wayland roundtrip. Fall back to matching by connector name so we don't treat
// the same physical monitor as removed+added.
static int find_slot_by_connector(const char *connector) {
    if (!connector) return -1;
    for (int i = 0; i < monitor_next_id; i++) {
        if (!monitor_slots[i].in_use) continue;
        const char *c = gdk_monitor_get_connector(monitor_slots[i].monitor);
        if (c && strcmp(c, connector) == 0) return i;
    }
    return -1;
}

GdkMonitor *shell_monitor_for_id(int id) {
    if (id < 0 || id >= SHELL_MAX_MONITORS) return NULL;
    if (!monitor_slots[id].in_use) return NULL;
    return monitor_slots[id].monitor;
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

static void sync_monitors(GListModel *model) {
    guint n = g_list_model_get_n_items(model);
    int seen[SHELL_MAX_MONITORS] = {0};

    for (guint i = 0; i < n; i++) {
        GdkMonitor *mon = GDK_MONITOR(g_list_model_get_item(model, i));
        int id = find_monitor_slot(mon);

        if (id < 0) {
            const char *conn = gdk_monitor_get_connector(mon);
            id = find_slot_by_connector(conn);
            if (id >= 0) {
                g_object_unref(monitor_slots[id].monitor);
                monitor_slots[id].monitor = g_object_ref(mon);
            }
        }

        if (id >= 0) {
            seen[id] = 1;
        } else {
            notify_monitor_added(mon);
            int new_id = find_monitor_slot(mon);
            if (new_id >= 0) seen[new_id] = 1;
        }

        g_object_unref(mon);
    }

    for (int i = 0; i < monitor_next_id; i++) {
        if (monitor_slots[i].in_use && !seen[i]) {
            g_object_unref(monitor_slots[i].monitor);
            monitor_slots[i].in_use  = 0;
            monitor_slots[i].monitor = NULL;
            zig_shell_monitor_removed(i);
        }
    }
}

static void on_monitors_changed(GListModel *model, guint position, guint removed,
                                 guint added, gpointer user_data) {
    (void)position; (void)removed; (void)added; (void)user_data;
    sync_monitors(model);
}

void shell_output_manager_init(void) {
    GdkDisplay *display = gdk_display_get_default();
    if (!display) {
        g_error("shell: no default GDK display");
        return;
    }

    GListModel *monitors = gdk_display_get_monitors(display);
    sync_monitors(monitors);
    g_signal_connect(monitors, "items-changed", G_CALLBACK(on_monitors_changed), NULL);
}
