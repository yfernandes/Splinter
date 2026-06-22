// GIO D-Bus client helper implementation.
// Only this file includes GLib/GIO headers; all GObject types stay here.
// The public API in dbus.h is clean enough for Zig @cImport.

#include <gio/gio.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stdlib.h>

#include "dbus.h"
#include "glib_log.h"

// ---------------------------------------------------------------------------
// Internal types
// ---------------------------------------------------------------------------

struct ShellDBusConn {
    GDBusConnection *gconn;
};

typedef struct {
    ShellDBusSignalFn callback;
    void             *user;
} SignalCtx;

typedef struct {
    ShellDBusReplyFn callback;
    void            *user;
    GDBusConnection *gconn;  // borrowed (conn outlives async call)
} AsyncCallCtx;

typedef struct {
    ShellDBusMethodFn method_fn;
    void             *user;
    GDBusNodeInfo    *node_info;  // freed on unregister
} RegisteredObj;

typedef struct {
    ShellDBusNameAcquiredFn on_acquired;
    ShellDBusNameLostFn     on_lost;
    void                   *user;
} OwnNameCtx;

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// Parse args_text+args_type into a GVariant*, or NULL for a no-arg call.
// On parse error logs and returns NULL; *params_out is caller-owned (g_variant_unref).
static GVariant *parse_args(const char *args_text, const char *args_type,
                             const char *ctx_label)
{
    if (!args_text || args_text[0] == '\0') return NULL;

    const GVariantType *gtype = args_type ? G_VARIANT_TYPE(args_type) : NULL;
    GError *err = NULL;
    GVariant *v = g_variant_parse(gtype, args_text, NULL, NULL, &err);
    if (!v) {
        g_warning("dbus[%s]: bad args '%s': %s", ctx_label, args_text, err->message);
        g_error_free(err);
    }
    return v;
}

// ---------------------------------------------------------------------------
// Connection lifecycle
// ---------------------------------------------------------------------------

ShellDBusConn *shell_dbus_connect(int bus_type)
{
    GBusType gbus = (bus_type == SHELL_DBUS_SYSTEM) ? G_BUS_TYPE_SYSTEM
                                                     : G_BUS_TYPE_SESSION;
    GError *err = NULL;
    GDBusConnection *gconn = g_bus_get_sync(gbus, NULL, &err);
    if (!gconn) {
        g_warning("dbus: connect to %s bus failed: %s",
                  (bus_type == SHELL_DBUS_SYSTEM) ? "system" : "session",
                  err->message);
        g_error_free(err);
        return NULL;
    }
    ShellDBusConn *conn = g_new(ShellDBusConn, 1);
    conn->gconn = gconn;
    return conn;
}

void shell_dbus_unref(ShellDBusConn *conn)
{
    if (!conn) return;
    g_object_unref(conn->gconn);
    g_free(conn);
}

// ---------------------------------------------------------------------------
// Synchronous method call
// ---------------------------------------------------------------------------

char *shell_dbus_call_sync(ShellDBusConn *conn,
                           const char *destination, const char *object_path,
                           const char *interface_name, const char *method_name,
                           const char *args_text, const char *args_type,
                           const char *reply_type)
{
    char label[128];
    snprintf(label, sizeof(label), "%s.%s", interface_name, method_name);

    GVariant *params = parse_args(args_text, args_type, label);
    const GVariantType *rtype = reply_type ? G_VARIANT_TYPE(reply_type) : NULL;

    GError *err = NULL;
    GVariant *reply = g_dbus_connection_call_sync(
        conn->gconn, destination, object_path, interface_name, method_name,
        params, rtype, G_DBUS_CALL_FLAGS_NONE, -1, NULL, &err);

    if (params) g_variant_unref(params);

    if (!reply) {
        g_warning("dbus: %s failed: %s", label, err->message);
        g_error_free(err);
        return NULL;
    }
    char *text = g_variant_print(reply, TRUE);
    g_variant_unref(reply);
    return text;
}

// ---------------------------------------------------------------------------
// Async method call
// ---------------------------------------------------------------------------

static void on_async_call_done(GObject *source, GAsyncResult *res, gpointer data)
{
    AsyncCallCtx *ctx = data;
    GError *err = NULL;
    GVariant *reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), res, &err);

    if (reply) {
        char *text = g_variant_print(reply, TRUE);
        ctx->callback(text, NULL, ctx->user);
        g_free(text);
        g_variant_unref(reply);
    } else {
        ctx->callback(NULL, err->message, ctx->user);
        g_error_free(err);
    }
    g_free(ctx);
}

void shell_dbus_call(ShellDBusConn *conn,
                     const char *destination, const char *object_path,
                     const char *interface_name, const char *method_name,
                     const char *args_text, const char *args_type,
                     ShellDBusReplyFn callback, void *user)
{
    char label[128];
    snprintf(label, sizeof(label), "%s.%s", interface_name, method_name);

    GVariant *params = parse_args(args_text, args_type, label);

    AsyncCallCtx *ctx = g_new(AsyncCallCtx, 1);
    ctx->callback = callback;
    ctx->user     = user;
    ctx->gconn    = conn->gconn;

    g_dbus_connection_call(conn->gconn, destination, object_path,
                           interface_name, method_name,
                           params, NULL, G_DBUS_CALL_FLAGS_NONE, -1, NULL,
                           on_async_call_done, ctx);
    if (params) g_variant_unref(params);
}

// ---------------------------------------------------------------------------
// Property helpers
// ---------------------------------------------------------------------------

char *shell_dbus_get_property(ShellDBusConn *conn,
                              const char *destination, const char *object_path,
                              const char *interface_name, const char *property_name)
{
    // Build args text "('iface', 'prop')" using safe g_strdup_printf.
    char *esc_iface = g_strescape(interface_name, NULL);
    char *esc_prop  = g_strescape(property_name, NULL);
    char *args_text = g_strdup_printf("('%s', '%s')", esc_iface, esc_prop);
    g_free(esc_iface);
    g_free(esc_prop);

    char *reply_text = shell_dbus_call_sync(conn, destination, object_path,
                                            "org.freedesktop.DBus.Properties", "Get",
                                            args_text, "(ss)", "(v)");
    g_free(args_text);
    if (!reply_text) return NULL;

    // Reply is "(v)" — a tuple wrapping the variant box.
    // Unwrap tuple → v → inner value.
    GError *err = NULL;
    GVariant *tuple = g_variant_parse(NULL, reply_text, NULL, NULL, &err);
    g_free(reply_text);
    if (!tuple) { g_error_free(err); return NULL; }

    GVariant *box   = g_variant_get_child_value(tuple, 0);
    GVariant *inner = g_variant_get_variant(box);
    char *result = g_variant_print(inner, TRUE);
    g_variant_unref(inner);
    g_variant_unref(box);
    g_variant_unref(tuple);
    return result;
}

char *shell_dbus_get_all_properties(ShellDBusConn *conn,
                                    const char *destination, const char *object_path,
                                    const char *interface_name)
{
    char *esc_iface = g_strescape(interface_name, NULL);
    char *args_text = g_strdup_printf("('%s',)", esc_iface);
    g_free(esc_iface);

    char *reply_text = shell_dbus_call_sync(conn, destination, object_path,
                                            "org.freedesktop.DBus.Properties", "GetAll",
                                            args_text, "(s)", "(a{sv})");
    g_free(args_text);
    if (!reply_text) return NULL;

    // Reply is "(a{sv})" — unwrap the outer tuple to expose just the a{sv}.
    GError *err = NULL;
    GVariant *tuple = g_variant_parse(NULL, reply_text, NULL, NULL, &err);
    g_free(reply_text);
    if (!tuple) { g_error_free(err); return NULL; }

    GVariant *dict = g_variant_get_child_value(tuple, 0);
    char *result = g_variant_print(dict, TRUE);
    g_variant_unref(dict);
    g_variant_unref(tuple);
    return result;
}

// ---------------------------------------------------------------------------
// Signal subscription
// ---------------------------------------------------------------------------

static void on_signal(GDBusConnection *gconn,
                      const gchar *sender_name, const gchar *object_path,
                      const gchar *interface_name, const gchar *signal_name,
                      GVariant *parameters, gpointer data)
{
    (void)gconn;
    SignalCtx *ctx = data;
    char *text = g_variant_print(parameters, TRUE);
    ctx->callback(sender_name, object_path, interface_name, signal_name, text, ctx->user);
    g_free(text);
}

static void free_signal_ctx(gpointer ptr) { g_free(ptr); }

ShellDBusSubId shell_dbus_signal_subscribe(ShellDBusConn *conn,
                                           const char *sender,
                                           const char *interface_name,
                                           const char *signal_name,
                                           const char *object_path,
                                           ShellDBusSignalFn callback,
                                           void *user)
{
    if (!callback) return 0;

    SignalCtx *ctx = g_new(SignalCtx, 1);
    ctx->callback = callback;
    ctx->user     = user;

    guint id = g_dbus_connection_signal_subscribe(
        conn->gconn, sender, interface_name, signal_name, object_path,
        NULL, G_DBUS_SIGNAL_FLAGS_NONE, on_signal, ctx, free_signal_ctx);
    return (ShellDBusSubId)id;
}

void shell_dbus_signal_unsubscribe(ShellDBusConn *conn, ShellDBusSubId id)
{
    if (id == 0) return;
    g_dbus_connection_signal_unsubscribe(conn->gconn, (guint)id);
}

// ---------------------------------------------------------------------------
// ObjectManager
// ---------------------------------------------------------------------------

int shell_dbus_object_manager_walk(ShellDBusConn *conn,
                                   const char *destination,
                                   const char *object_manager_path,
                                   ShellDBusObjectFn callback,
                                   void *user)
{
    char *reply_text = shell_dbus_call_sync(
        conn, destination, object_manager_path,
        "org.freedesktop.DBus.ObjectManager", "GetManagedObjects",
        NULL, NULL, "(a{oa{sa{sv}}})");
    if (!reply_text) return -1;

    GError *err = NULL;
    GVariant *tuple = g_variant_parse(NULL, reply_text, NULL, NULL, &err);
    g_free(reply_text);
    if (!tuple) { g_error_free(err); return -1; }

    // reply is "(a{oa{sa{sv}}})" — objects dict is child 0.
    GVariant *objects = g_variant_get_child_value(tuple, 0);

    GVariantIter obj_iter;
    g_variant_iter_init(&obj_iter, objects);
    GVariant *obj_entry;
    while ((obj_entry = g_variant_iter_next_value(&obj_iter)) != NULL) {
        GVariant *path_v   = g_variant_get_child_value(obj_entry, 0);
        GVariant *ifaces_v = g_variant_get_child_value(obj_entry, 1);
        const char *obj_path = g_variant_get_string(path_v, NULL);

        GVariantIter iface_iter;
        g_variant_iter_init(&iface_iter, ifaces_v);
        GVariant *iface_entry;
        while ((iface_entry = g_variant_iter_next_value(&iface_iter)) != NULL) {
            GVariant *iface_name_v = g_variant_get_child_value(iface_entry, 0);
            GVariant *props_v      = g_variant_get_child_value(iface_entry, 1);
            const char *iface_name = g_variant_get_string(iface_name_v, NULL);
            char *props_text = g_variant_print(props_v, TRUE);

            callback(obj_path, iface_name, props_text, user);

            g_free(props_text);
            g_variant_unref(props_v);
            g_variant_unref(iface_name_v);
            g_variant_unref(iface_entry);
        }

        g_variant_unref(ifaces_v);
        g_variant_unref(path_v);
        g_variant_unref(obj_entry);
    }

    g_variant_unref(objects);
    g_variant_unref(tuple);
    return 0;
}

ShellDBusSubId shell_dbus_object_manager_watch_added(ShellDBusConn *conn,
                                                     const char *sender,
                                                     ShellDBusSignalFn callback,
                                                     void *user)
{
    return shell_dbus_signal_subscribe(
        conn, sender,
        "org.freedesktop.DBus.ObjectManager", "InterfacesAdded",
        NULL, callback, user);
}

ShellDBusSubId shell_dbus_object_manager_watch_removed(ShellDBusConn *conn,
                                                       const char *sender,
                                                       ShellDBusSignalFn callback,
                                                       void *user)
{
    return shell_dbus_signal_subscribe(
        conn, sender,
        "org.freedesktop.DBus.ObjectManager", "InterfacesRemoved",
        NULL, callback, user);
}

// ---------------------------------------------------------------------------
// Own a service name
// ---------------------------------------------------------------------------

static void on_name_acquired(GDBusConnection *gconn, const gchar *name, gpointer data)
{
    (void)gconn;
    OwnNameCtx *ctx = data;
    if (ctx->on_acquired) ctx->on_acquired(name, ctx->user);
}

static void on_name_lost(GDBusConnection *gconn, const gchar *name, gpointer data)
{
    (void)gconn;
    OwnNameCtx *ctx = data;
    if (ctx->on_lost) ctx->on_lost(name, ctx->user);
}

static void free_own_name_ctx(gpointer ptr) { g_free(ptr); }

uint32_t shell_dbus_own_name(int bus_type, const char *name, int replace_existing,
                             ShellDBusNameAcquiredFn on_acquired,
                             ShellDBusNameLostFn on_lost,
                             void *user)
{
    GBusType gbus = (bus_type == SHELL_DBUS_SYSTEM) ? G_BUS_TYPE_SYSTEM
                                                     : G_BUS_TYPE_SESSION;
    OwnNameCtx *ctx = g_new(OwnNameCtx, 1);
    ctx->on_acquired = on_acquired;
    ctx->on_lost     = on_lost;
    ctx->user        = user;

    GBusNameOwnerFlags flags = G_BUS_NAME_OWNER_FLAGS_NONE;
    if (replace_existing) flags |= G_BUS_NAME_OWNER_FLAGS_REPLACE;

    guint id = g_bus_own_name(gbus, name, flags,
                               NULL, on_name_acquired, on_name_lost,
                               ctx, free_own_name_ctx);
    return (uint32_t)id;
}

void shell_dbus_unown_name(uint32_t owner_id)
{
    if (owner_id) g_bus_unown_name(owner_id);
}

// ---------------------------------------------------------------------------
// Export an object / interface
// ---------------------------------------------------------------------------

static void handle_method_call(GDBusConnection *gconn,
                                const gchar *sender,
                                const gchar *object_path,
                                const gchar *interface_name,
                                const gchar *method_name,
                                GVariant *parameters,
                                GDBusMethodInvocation *invocation,
                                gpointer data)
{
    (void)gconn;
    RegisteredObj *obj = data;
    char *params_text = g_variant_print(parameters, TRUE);
    obj->method_fn(object_path, interface_name, method_name, params_text,
                   sender, invocation, obj->user);
    g_free(params_text);
    // Zig is responsible for completing invocation via shell_dbus_return_value/error.
}

static const GDBusInterfaceVTable s_vtable = {
    .method_call  = handle_method_call,
    .get_property = NULL,
    .set_property = NULL,
};

static void free_registered_obj(gpointer ptr)
{
    RegisteredObj *obj = ptr;
    g_dbus_node_info_unref(obj->node_info);
    g_free(obj);
}

uint32_t shell_dbus_register_object(ShellDBusConn *conn,
                                    const char *object_path,
                                    const char *introspection_xml,
                                    ShellDBusMethodFn method_call_fn,
                                    void *user)
{
    GError *err = NULL;
    GDBusNodeInfo *node = g_dbus_node_info_new_for_xml(introspection_xml, &err);
    if (!node) {
        g_warning("dbus: bad introspection XML: %s", err->message);
        g_error_free(err);
        return 0;
    }
    if (!node->interfaces || !node->interfaces[0]) {
        g_warning("dbus: introspection XML has no interfaces");
        g_dbus_node_info_unref(node);
        return 0;
    }

    RegisteredObj *obj = g_new(RegisteredObj, 1);
    obj->method_fn = method_call_fn;
    obj->user      = user;
    obj->node_info = node;

    guint id = g_dbus_connection_register_object(
        conn->gconn, object_path, node->interfaces[0],
        &s_vtable, obj, free_registered_obj, &err);
    if (id == 0) {
        g_warning("dbus: register_object '%s' failed: %s", object_path, err->message);
        g_error_free(err);
        g_dbus_node_info_unref(node);
        g_free(obj);
        return 0;
    }
    return (uint32_t)id;
}

void shell_dbus_return_value(void *invocation, const char *reply_text)
{
    GDBusMethodInvocation *inv = invocation;
    if (!reply_text || reply_text[0] == '\0') {
        g_dbus_method_invocation_return_value(inv, NULL);
        return;
    }
    GError *err = NULL;
    GVariant *v = g_variant_parse(NULL, reply_text, NULL, NULL, &err);
    if (!v) {
        g_warning("dbus_return_value: bad text '%s': %s", reply_text, err->message);
        g_error_free(err);
        g_dbus_method_invocation_return_dbus_error(
            inv, "org.freedesktop.DBus.Error.Failed", "bad reply format");
        return;
    }
    g_dbus_method_invocation_return_value(inv, v);
    g_variant_unref(v);
}

void shell_dbus_return_error(void *invocation,
                             const char *error_name, const char *error_message)
{
    g_dbus_method_invocation_return_dbus_error(invocation, error_name, error_message);
}

void shell_dbus_unregister_object(ShellDBusConn *conn, uint32_t registration_id)
{
    if (registration_id)
        g_dbus_connection_unregister_object(conn->gconn, registration_id);
}

int shell_dbus_emit_signal(ShellDBusConn *conn,
                           const char *destination_bus_name,
                           const char *object_path,
                           const char *interface_name,
                           const char *signal_name,
                           const char *params_text,
                           const char *params_type)
{
    GVariant *params = parse_args(params_text, params_type, signal_name);
    GError *err = NULL;
    gboolean ok = g_dbus_connection_emit_signal(
        conn->gconn,
        destination_bus_name,
        object_path,
        interface_name,
        signal_name,
        params,
        &err);
    if (!ok) {
        g_warning("dbus: emit %s.%s failed: %s",
                  interface_name, signal_name, err->message);
        g_error_free(err);
        if (params) g_variant_unref(params);
        return -1;
    }
    if (params) g_variant_unref(params);
    return 0;
}

// ---------------------------------------------------------------------------
// GVariant text helpers
// ---------------------------------------------------------------------------

// Parse text back to GVariant for typed extraction.
// Returns a floating reference on success; caller must g_variant_unref.
static GVariant *parse_text(const char *text)
{
    GError *err = NULL;
    GVariant *v = g_variant_parse(NULL, text, NULL, NULL, &err);
    if (!v) { g_error_free(err); }
    return v;
}

int shell_dbus_text_get_bool(const char *text, int *out)
{
    GVariant *v = parse_text(text);
    if (!v) return -1;
    if (!g_variant_is_of_type(v, G_VARIANT_TYPE_BOOLEAN)) { g_variant_unref(v); return -1; }
    *out = g_variant_get_boolean(v) ? 1 : 0;
    g_variant_unref(v);
    return 0;
}

int shell_dbus_text_get_u8(const char *text, uint8_t *out)
{
    GVariant *v = parse_text(text);
    if (!v) return -1;
    if (!g_variant_is_of_type(v, G_VARIANT_TYPE_BYTE)) { g_variant_unref(v); return -1; }
    *out = g_variant_get_byte(v);
    g_variant_unref(v);
    return 0;
}

int shell_dbus_text_get_i32(const char *text, int32_t *out)
{
    GVariant *v = parse_text(text);
    if (!v) return -1;
    if (!g_variant_is_of_type(v, G_VARIANT_TYPE_INT32)) { g_variant_unref(v); return -1; }
    *out = g_variant_get_int32(v);
    g_variant_unref(v);
    return 0;
}

int shell_dbus_text_get_u32(const char *text, uint32_t *out)
{
    GVariant *v = parse_text(text);
    if (!v) return -1;
    if (!g_variant_is_of_type(v, G_VARIANT_TYPE_UINT32)) { g_variant_unref(v); return -1; }
    *out = g_variant_get_uint32(v);
    g_variant_unref(v);
    return 0;
}

int shell_dbus_text_get_i64(const char *text, int64_t *out)
{
    GVariant *v = parse_text(text);
    if (!v) return -1;
    if (!g_variant_is_of_type(v, G_VARIANT_TYPE_INT64)) { g_variant_unref(v); return -1; }
    *out = g_variant_get_int64(v);
    g_variant_unref(v);
    return 0;
}

int shell_dbus_text_get_u64(const char *text, uint64_t *out)
{
    GVariant *v = parse_text(text);
    if (!v) return -1;
    if (!g_variant_is_of_type(v, G_VARIANT_TYPE_UINT64)) { g_variant_unref(v); return -1; }
    *out = g_variant_get_uint64(v);
    g_variant_unref(v);
    return 0;
}

int shell_dbus_text_get_double(const char *text, double *out)
{
    GVariant *v = parse_text(text);
    if (!v) return -1;
    if (!g_variant_is_of_type(v, G_VARIANT_TYPE_DOUBLE)) { g_variant_unref(v); return -1; }
    *out = g_variant_get_double(v);
    g_variant_unref(v);
    return 0;
}

char *shell_dbus_text_get_string(const char *text)
{
    GVariant *v = parse_text(text);
    if (!v) return NULL;
    gboolean ok = g_variant_is_of_type(v, G_VARIANT_TYPE_STRING) ||
                  g_variant_is_of_type(v, G_VARIANT_TYPE_OBJECT_PATH);
    if (!ok) { g_variant_unref(v); return NULL; }
    char *s = g_strdup(g_variant_get_string(v, NULL));
    g_variant_unref(v);
    return s;
}

int shell_dbus_text_dict_iter(const char *dict_text, ShellDBusDictFn callback, void *user)
{
    if (!dict_text || !callback) return -1;

    GError *err = NULL;
    GVariant *dict = g_variant_parse(G_VARIANT_TYPE("a{sv}"), dict_text, NULL, NULL, &err);
    if (!dict) {
        g_warning("dbus_text_dict_iter: parse failed: %s", err->message);
        g_error_free(err);
        return -1;
    }

    GVariantIter iter;
    g_variant_iter_init(&iter, dict);
    GVariant *entry;
    while ((entry = g_variant_iter_next_value(&iter)) != NULL) {
        GVariant *key_v = g_variant_get_child_value(entry, 0);
        GVariant *box   = g_variant_get_child_value(entry, 1);
        GVariant *inner = g_variant_get_variant(box);

        const char *key      = g_variant_get_string(key_v, NULL);
        char       *val_text = g_variant_print(inner, TRUE);

        callback(key, val_text, user);

        g_free(val_text);
        g_variant_unref(inner);
        g_variant_unref(box);
        g_variant_unref(key_v);
        g_variant_unref(entry);
    }

    g_variant_unref(dict);
    return 0;
}

int shell_dbus_text_array_iter(const char *array_text, ShellDBusArrayFn callback, void *user)
{
    if (!array_text || !callback) return -1;

    GError *err = NULL;
    GVariant *array = g_variant_parse(NULL, array_text, NULL, NULL, &err);
    if (!array) {
        g_warning("dbus_text_array_iter: parse failed: %s", err->message);
        g_error_free(err);
        return -1;
    }
    if (!g_variant_type_is_array(g_variant_get_type(array))) {
        g_warning("dbus_text_array_iter: not an array: %s",
                  g_variant_get_type_string(array));
        g_variant_unref(array);
        return -1;
    }

    GVariantIter iter;
    g_variant_iter_init(&iter, array);
    GVariant *elem;
    while ((elem = g_variant_iter_next_value(&iter)) != NULL) {
        char *elem_text = g_variant_print(elem, TRUE);
        callback(elem_text, user);
        g_free(elem_text);
        g_variant_unref(elem);
    }

    g_variant_unref(array);
    return 0;
}

char *shell_dbus_text_tuple_get(const char *tuple_text, int index)
{
    if (!tuple_text || index < 0) return NULL;

    GError *err = NULL;
    GVariant *v = g_variant_parse(NULL, tuple_text, NULL, NULL, &err);
    if (!v) { g_error_free(err); return NULL; }

    if (!g_variant_is_container(v) || (gsize)index >= g_variant_n_children(v)) {
        g_variant_unref(v);
        return NULL;
    }

    GVariant *child = g_variant_get_child_value(v, (gsize)index);
    char *text = g_variant_print(child, TRUE);
    g_variant_unref(child);
    g_variant_unref(v);
    return text;
}

// ---------------------------------------------------------------------------
// Memory
// ---------------------------------------------------------------------------

void shell_dbus_free_string(char *str) { g_free(str); }
