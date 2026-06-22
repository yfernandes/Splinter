#pragma once
// GIO D-Bus client helper — opaque C API, safe to @cImport from Zig.
// No GLib/GIO types cross this header; all GObject interaction stays in dbus.c.
//
// Threading: every callback fires on the GLib main loop thread (the same thread
// that drives GTK), so broker.publish() requires no extra marshalling.

#include <stdint.h>
#include <stddef.h>

// Opaque connection handle (wraps GDBusConnection*).
typedef struct ShellDBusConn ShellDBusConn;

// Bus type constants (mirror GBusType).
#define SHELL_DBUS_SYSTEM  0
#define SHELL_DBUS_SESSION 1

// Opaque signal-subscription id returned by shell_dbus_signal_subscribe.
// 0 is the unsubscribed/invalid value.
typedef uint32_t ShellDBusSubId;

// ---------------------------------------------------------------------------
// Callback types — all fire on the GLib main loop thread.
// ---------------------------------------------------------------------------

// Signal arrived.  body_text is g_variant_print(params, TRUE) — type-annotated
// GVariant text.  Valid only for the duration of the callback; do not free.
typedef void (*ShellDBusSignalFn)(
    const char *sender,
    const char *object_path,
    const char *interface_name,
    const char *signal_name,
    const char *body_text,
    void       *user
);

// Async method-call reply.  Exactly one of reply_text / error_msg is non-NULL.
// reply_text is g_variant_print output.  Valid only for the duration of the callback.
typedef void (*ShellDBusReplyFn)(
    const char *reply_text,
    const char *error_msg,
    void       *user
);

// Exported-object method call.  params_text: g_variant_print of incoming params.
// invocation: opaque GDBusMethodInvocation* — pass to shell_dbus_return_value or
// shell_dbus_return_error; do NOT call both, and do NOT free it yourself.
typedef void (*ShellDBusMethodFn)(
    const char *object_path,
    const char *interface_name,
    const char *method_name,
    const char *params_text,
    const char *sender,
    void       *invocation,
    void       *user
);

// ObjectManager enumeration.  properties_text: g_variant_print of the a{sv} for
// this interface.  Valid only for the duration of the callback.
typedef void (*ShellDBusObjectFn)(
    const char *object_path,
    const char *interface_name,
    const char *properties_text,
    void       *user
);

// D-Bus name ownership.
typedef void (*ShellDBusNameAcquiredFn)(const char *name, void *user);
typedef void (*ShellDBusNameLostFn)(const char *name, void *user);

// GVariant text dict / array / tuple iteration callbacks.
// value_text / elem_text: g_variant_print output of the inner (unboxed) value.
// Valid only for the duration of the callback.
typedef void (*ShellDBusDictFn)(const char *key, const char *value_text, void *user);
typedef void (*ShellDBusArrayFn)(const char *elem_text, void *user);

// ---------------------------------------------------------------------------
// Connection lifecycle
// ---------------------------------------------------------------------------

// Returns NULL on failure (logs via GLib).  GIO connections are lazily shared;
// the same underlying GDBusConnection is reused across identical bus_type calls.
ShellDBusConn *shell_dbus_connect(int bus_type);
void           shell_dbus_unref(ShellDBusConn *conn);

// ---------------------------------------------------------------------------
// Method calls
// ---------------------------------------------------------------------------

// Synchronous method call.
//   args_text  — GVariant text tuple, e.g. "('iface', 'Prop')", or NULL for ().
//   args_type  — GVariant type string for args, e.g. "(ss)", or NULL to infer.
//   reply_type — expected reply type string, e.g. "(v)", or NULL to accept any.
// Returns: g_malloc'd GVariant text (full reply tuple), or NULL on error.
// Caller frees with shell_dbus_free_string().
char *shell_dbus_call_sync(
    ShellDBusConn *conn,
    const char    *destination,
    const char    *object_path,
    const char    *interface_name,
    const char    *method_name,
    const char    *args_text,
    const char    *args_type,
    const char    *reply_type
);

// Async method call; callback fires on the main loop.
void shell_dbus_call(
    ShellDBusConn   *conn,
    const char      *destination,
    const char      *object_path,
    const char      *interface_name,
    const char      *method_name,
    const char      *args_text,
    const char      *args_type,
    ShellDBusReplyFn callback,
    void            *user
);

// ---------------------------------------------------------------------------
// Property helpers  (convenience wrappers over org.freedesktop.DBus.Properties)
// ---------------------------------------------------------------------------

// Get a single property.  Returns the unwrapped (de-boxed) GVariant text, or
// NULL on error.  Caller frees with shell_dbus_free_string().
char *shell_dbus_get_property(
    ShellDBusConn *conn,
    const char    *destination,
    const char    *object_path,
    const char    *interface_name,
    const char    *property_name
);

// GetAll — returns the a{sv} body text (outer tuple unwrapped), or NULL.
// Caller frees with shell_dbus_free_string().
char *shell_dbus_get_all_properties(
    ShellDBusConn *conn,
    const char    *destination,
    const char    *object_path,
    const char    *interface_name
);

// ---------------------------------------------------------------------------
// Signal subscription
// ---------------------------------------------------------------------------

// sender, interface_name, signal_name, object_path: NULL matches any.
// Returns 0 if the parameters are invalid (cb must not be NULL).
ShellDBusSubId shell_dbus_signal_subscribe(
    ShellDBusConn    *conn,
    const char       *sender,
    const char       *interface_name,
    const char       *signal_name,
    const char       *object_path,
    ShellDBusSignalFn callback,
    void             *user
);

void shell_dbus_signal_unsubscribe(ShellDBusConn *conn, ShellDBusSubId id);

// ---------------------------------------------------------------------------
// ObjectManager
// ---------------------------------------------------------------------------

// Walk GetManagedObjects; cb is called once per (object_path, interface_name).
// Returns 0 on success, -1 on error.
int shell_dbus_object_manager_walk(
    ShellDBusConn    *conn,
    const char       *destination,
    const char       *object_manager_path,
    ShellDBusObjectFn callback,
    void             *user
);

// Subscribe to InterfacesAdded / InterfacesRemoved on the ObjectManager.
// Shorthand over shell_dbus_signal_subscribe with the right interface/signal.
ShellDBusSubId shell_dbus_object_manager_watch_added(
    ShellDBusConn    *conn,
    const char       *sender,
    ShellDBusSignalFn callback,
    void             *user
);

ShellDBusSubId shell_dbus_object_manager_watch_removed(
    ShellDBusConn    *conn,
    const char       *sender,
    ShellDBusSignalFn callback,
    void             *user
);

// ---------------------------------------------------------------------------
// Own a service name
// ---------------------------------------------------------------------------

// Returns owner_id for shell_dbus_unown_name.  0 on invalid parameters.
uint32_t shell_dbus_own_name(
    int                     bus_type,
    const char             *name,
    int                     replace_existing,
    ShellDBusNameAcquiredFn on_acquired,
    ShellDBusNameLostFn     on_lost,
    void                   *user
);

void shell_dbus_unown_name(uint32_t owner_id);

// ---------------------------------------------------------------------------
// Export an object / interface
// ---------------------------------------------------------------------------

// introspection_xml: the <node> XML for the interface(s) to expose.
// Returns registration_id for shell_dbus_unregister_object.  0 on error.
uint32_t shell_dbus_register_object(
    ShellDBusConn     *conn,
    const char        *object_path,
    const char        *introspection_xml,
    ShellDBusMethodFn  method_call_fn,
    void              *user
);

// Complete a method invocation with a return value.
// reply_text: GVariant text tuple (may be "()" for void replies), or NULL.
void shell_dbus_return_value(void *invocation, const char *reply_text);

// Complete a method invocation with a D-Bus error.
void shell_dbus_return_error(
    void       *invocation,
    const char *error_name,
    const char *error_message
);

void shell_dbus_unregister_object(ShellDBusConn *conn, uint32_t registration_id);

// Emit a signal from an exported or owned object path.
// params_text: GVariant text tuple matching the signal args, or NULL for no args.
// params_type: optional GVariant tuple type, e.g. "(uu)".
// Returns 0 on success, -1 on parse/emit failure.
int shell_dbus_emit_signal(
    ShellDBusConn *conn,
    const char    *destination_bus_name,
    const char    *object_path,
    const char    *interface_name,
    const char    *signal_name,
    const char    *params_text,
    const char    *params_type
);

// ---------------------------------------------------------------------------
// GVariant text helpers  (C-side parsing avoids a full Zig GVariant parser)
// ---------------------------------------------------------------------------

// Parse typed values out of annotated GVariant text (output of g_variant_print(v,TRUE)).
// All return 0 on success, -1 on type mismatch or parse error.
int shell_dbus_text_get_bool  (const char *text, int      *out);
int shell_dbus_text_get_u8    (const char *text, uint8_t  *out);
int shell_dbus_text_get_i32   (const char *text, int32_t  *out);
int shell_dbus_text_get_u32   (const char *text, uint32_t *out);
int shell_dbus_text_get_i64   (const char *text, int64_t  *out);
int shell_dbus_text_get_u64   (const char *text, uint64_t *out);
int shell_dbus_text_get_double(const char *text, double   *out);

// Returns a g_malloc'd copy of the string value (strips quotes / type annotation).
// Returns NULL on type mismatch or parse error.  Caller frees with shell_dbus_free_string().
char *shell_dbus_text_get_string(const char *text);

// Iterate an a{sv} text; cb receives each key + unboxed value text.
// Returns 0 on success, -1 on parse error.
int shell_dbus_text_dict_iter(
    const char    *dict_text,
    ShellDBusDictFn callback,
    void          *user
);

// Iterate an array text (as, ay, …); cb receives each element text.
int shell_dbus_text_array_iter(
    const char     *array_text,
    ShellDBusArrayFn callback,
    void           *user
);

// Extract tuple element [index] as g_malloc'd text.  NULL on error.
// Caller frees with shell_dbus_free_string().
char *shell_dbus_text_tuple_get(const char *tuple_text, int index);

// ---------------------------------------------------------------------------
// Memory
// ---------------------------------------------------------------------------

// Free a string returned by this API (calls g_free).
void shell_dbus_free_string(char *str);
