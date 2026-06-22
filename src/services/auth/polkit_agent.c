#include "polkit_agent.h"

#include <glib.h>
#include <gio/gio.h>
#include <polkit/polkit.h>

// Define _POLKIT_AGENT_COMPILATION so individual polkitagent sub-headers
// accept being included via the umbrella header below.
#define _POLKIT_AGENT_COMPILATION
#include <polkitagent/polkitagent.h>

#include <string.h>
#include <unistd.h>

// ---------------------------------------------------------------------------
// Per-request state
// ---------------------------------------------------------------------------

#define MAX_POLKIT_REQUESTS 8

typedef struct {
    char               *cookie;            // owned; NULL when slot is free
    GTask              *task;              // async result for initiate_authentication
    GCancellable       *cancellable;       // ref'd from initiate_authentication
    gulong              cancel_id;         // g_cancellable_connect handle
    PolkitAgentSession *session;           // NULL until start_session called
    gulong              req_handler;
    gulong              info_handler;
    gulong              error_handler;
    gulong              completed_handler;
    uint32_t            next_prompt_id;
} PolkitRequest;

static PolkitRequest g_requests[MAX_POLKIT_REQUESTS];
static gpointer      g_reg_handle = NULL;

// ---------------------------------------------------------------------------
// Request slot helpers
// ---------------------------------------------------------------------------

static PolkitRequest *find_request(const char *cookie) {
    for (int i = 0; i < MAX_POLKIT_REQUESTS; i++) {
        if (g_requests[i].cookie && strcmp(g_requests[i].cookie, cookie) == 0)
            return &g_requests[i];
    }
    return NULL;
}

static PolkitRequest *alloc_request(const char *cookie) {
    for (int i = 0; i < MAX_POLKIT_REQUESTS; i++) {
        if (!g_requests[i].cookie) {
            memset(&g_requests[i], 0, sizeof(PolkitRequest));
            g_requests[i].cookie = g_strdup(cookie);
            return &g_requests[i];
        }
    }
    return NULL;
}

// Disconnect session signals, cancel session if requested, unref everything,
// and free the cookie.  Callers must complete the GTask before calling this
// (set req->task = NULL after completing it).
static void release_request(PolkitRequest *req, bool cancel_session) {
    if (!req->cookie) return;

    // Disconnect the cancellable handler to avoid re-entry.
    if (req->cancellable && req->cancel_id) {
        g_cancellable_disconnect(req->cancellable, req->cancel_id);
        req->cancel_id = 0;
    }
    g_clear_object(&req->cancellable);

    // Complete the task with a generic error if somehow still pending.
    if (req->task) {
        g_task_return_new_error(req->task, G_IO_ERROR, G_IO_ERROR_CANCELLED,
                                "polkit: request ended");
        g_clear_object(&req->task);
    }

    // Disconnect session signals then optionally cancel.
    if (req->session) {
        if (req->req_handler)       { g_signal_handler_disconnect(req->session, req->req_handler);       req->req_handler = 0; }
        if (req->info_handler)      { g_signal_handler_disconnect(req->session, req->info_handler);      req->info_handler = 0; }
        if (req->error_handler)     { g_signal_handler_disconnect(req->session, req->error_handler);     req->error_handler = 0; }
        if (req->completed_handler) { g_signal_handler_disconnect(req->session, req->completed_handler); req->completed_handler = 0; }

        if (cancel_session)
            polkit_agent_session_cancel(req->session);

        g_clear_object(&req->session);
    }

    g_free(req->cookie);
    req->cookie = NULL;
}

// ---------------------------------------------------------------------------
// GObject subclass definition
// ---------------------------------------------------------------------------

typedef struct { PolkitAgentListener  parent_instance; } ZigShellPolkitListener;
typedef struct { PolkitAgentListenerClass parent_class; } ZigShellPolkitListenerClass;

GType zig_shell_polkit_listener_get_type(void);
G_DEFINE_TYPE(ZigShellPolkitListener, zig_shell_polkit_listener, POLKIT_AGENT_TYPE_LISTENER)

// ---------------------------------------------------------------------------
// Session signal callbacks
// ---------------------------------------------------------------------------

static void on_session_request(PolkitAgentSession *session, gchar *text, gboolean echo_on, gpointer user_data) {
    (void)session;
    PolkitRequest *req = user_data;
    uint32_t pid = req->next_prompt_id++;
    zig_polkit_on_session_request(req->cookie, pid, text ? text : "", echo_on != FALSE);
}

static void on_session_show_info(PolkitAgentSession *session, gchar *text, gpointer user_data) {
    (void)session;
    PolkitRequest *req = user_data;
    zig_polkit_on_session_info(req->cookie, text ? text : "");
}

static void on_session_show_error(PolkitAgentSession *session, gchar *text, gpointer user_data) {
    (void)session;
    PolkitRequest *req = user_data;
    zig_polkit_on_session_error(req->cookie, text ? text : "");
}

static void on_session_completed(PolkitAgentSession *session, gboolean gained, gpointer user_data) {
    (void)session;
    PolkitRequest *req = user_data;

    // Notify Zig before we touch the GTask/session.
    zig_polkit_on_session_completed(req->cookie, gained != FALSE);

    // Take ownership of the task so release_request doesn't re-complete it.
    GTask *task = req->task;
    req->task = NULL;

    // Disconnect signals before releasing (we are inside the completed signal
    // but GLib allows this; it won't fire again after disconnect).
    release_request(req, false /* session already done */);

    if (task) {
        if (gained) {
            g_task_return_boolean(task, TRUE);
        } else {
            g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_FAILED,
                                    "polkit: authentication failed");
        }
        g_object_unref(task);
    }
}

static void on_cancellable_cancelled(GCancellable *cancellable, gpointer user_data) {
    (void)cancellable;
    PolkitRequest *req = user_data;

    // Zero cancel_id so release_request skips the disconnect (we're inside it).
    req->cancel_id = 0;

    zig_polkit_on_request_cancelled(req->cookie);

    GTask *task = req->task;
    req->task = NULL;

    release_request(req, true /* cancel the session */);

    if (task) {
        g_task_return_error(task,
            g_error_new_literal(G_IO_ERROR, G_IO_ERROR_CANCELLED,
                                "polkit: request cancelled by daemon"));
        g_object_unref(task);
    }
}

// ---------------------------------------------------------------------------
// initiate_authentication vfunc
// ---------------------------------------------------------------------------

static void zig_shell_polkit_listener_initiate_authentication(
        PolkitAgentListener *listener,
        const gchar *action_id, const gchar *message, const gchar *icon_name,
        PolkitDetails *details, const gchar *cookie,
        GList *identities, GCancellable *cancellable,
        GAsyncReadyCallback callback, gpointer user_data)
{
    PolkitRequest *req = alloc_request(cookie);
    if (!req) {
        GTask *task = g_task_new(listener, cancellable, callback, user_data);
        g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_NO_SPACE,
                                "polkit: too many concurrent requests");
        g_object_unref(task);
        return;
    }

    req->task = g_task_new(listener, cancellable, callback, user_data);

    if (cancellable) {
        req->cancellable = g_object_ref(cancellable);
        req->cancel_id = g_cancellable_connect(cancellable,
                G_CALLBACK(on_cancellable_cancelled), req, NULL);
    }

    // Serialize identities as '\n'-separated polkit_identity_to_string() values.
    GString *id_buf = g_string_new(NULL);
    for (GList *l = identities; l != NULL; l = l->next) {
        gchar *s = polkit_identity_to_string(POLKIT_IDENTITY(l->data));
        if (id_buf->len > 0) g_string_append_c(id_buf, '\n');
        g_string_append(id_buf, s ? s : "");
        g_free(s);
    }

    // Serialize details as '\n'-separated "key=value" pairs.
    GString *kv_buf = g_string_new(NULL);
    if (details) {
        gchar **keys = polkit_details_get_keys(details);
        if (keys) {
            for (int i = 0; keys[i]; i++) {
                const gchar *val = polkit_details_lookup(details, keys[i]);
                if (kv_buf->len > 0) g_string_append_c(kv_buf, '\n');
                g_string_append(kv_buf, keys[i]);
                g_string_append_c(kv_buf, '=');
                g_string_append(kv_buf, val ? val : "");
            }
            g_strfreev(keys);
        }
    }

    zig_polkit_on_request(
        cookie,
        action_id  ? action_id  : "",
        message    ? message    : "",
        icon_name  ? icon_name  : "",
        id_buf->str,
        kv_buf->str);

    g_string_free(id_buf, TRUE);
    g_string_free(kv_buf, TRUE);
}

static gboolean zig_shell_polkit_listener_initiate_authentication_finish(
        PolkitAgentListener *listener, GAsyncResult *res, GError **error)
{
    (void)listener;
    return g_task_propagate_boolean(G_TASK(res), error);
}

// ---------------------------------------------------------------------------
// GObject class / instance init
// ---------------------------------------------------------------------------

static void zig_shell_polkit_listener_class_init(ZigShellPolkitListenerClass *klass) {
    PolkitAgentListenerClass *lc = POLKIT_AGENT_LISTENER_CLASS(klass);
    lc->initiate_authentication        = zig_shell_polkit_listener_initiate_authentication;
    lc->initiate_authentication_finish = zig_shell_polkit_listener_initiate_authentication_finish;
}

static void zig_shell_polkit_listener_init(ZigShellPolkitListener *self) {
    (void)self;
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

bool polkit_agent_init(void) {
    memset(g_requests, 0, sizeof(g_requests));

    GError *err = NULL;
    PolkitSubject *subject = polkit_unix_session_new_for_process_sync(
            (gint)getpid(), NULL, &err);
    if (!subject) {
        g_warning("[polkit-agent] could not get unix session for pid %d: %s",
                  (int)getpid(), err ? err->message : "(unknown)");
        g_clear_error(&err);
        return false;
    }

    ZigShellPolkitListener *listener = g_object_new(
            zig_shell_polkit_listener_get_type(), NULL);

    g_reg_handle = polkit_agent_listener_register(
            POLKIT_AGENT_LISTENER(listener),
            POLKIT_AGENT_REGISTER_FLAGS_NONE,
            subject,
            NULL,   // default object path (/org/freedesktop/PolicyKit1/AuthenticationAgent)
            NULL,   // no cancellable
            &err);
    g_object_unref(subject);
    g_object_unref(listener);

    if (!g_reg_handle) {
        g_warning("[polkit-agent] registration failed: %s",
                  err ? err->message : "(unknown)");
        g_clear_error(&err);
        return false;
    }

    g_message("[polkit-agent] registered as authentication agent for pid %d", (int)getpid());
    return true;
}

void polkit_agent_teardown(void) {
    // Unregister first so no new requests arrive while we're cleaning up.
    if (g_reg_handle) {
        polkit_agent_listener_unregister(g_reg_handle);
        g_reg_handle = NULL;
        g_message("[polkit-agent] unregistered");
    }

    for (int i = 0; i < MAX_POLKIT_REQUESTS; i++) {
        if (g_requests[i].cookie)
            release_request(&g_requests[i], true);
    }
}

bool polkit_agent_start_session(const char *cookie, const char *identity_str) {
    PolkitRequest *req = find_request(cookie);
    if (!req) {
        g_warning("[polkit-agent] start_session: unknown cookie");
        return false;
    }
    if (req->session) {
        g_warning("[polkit-agent] start_session: session already active for this cookie");
        return false;
    }

    GError *err = NULL;
    PolkitIdentity *identity = polkit_identity_from_string(identity_str, &err);
    if (!identity) {
        g_warning("[polkit-agent] invalid identity string: %s",
                  err ? err->message : "(unknown)");
        g_clear_error(&err);
        return false;
    }

    PolkitAgentSession *session = polkit_agent_session_new(identity, cookie);
    g_object_unref(identity);

    req->session          = session;
    req->next_prompt_id   = 0;
    req->req_handler      = g_signal_connect(session, "request",    G_CALLBACK(on_session_request),    req);
    req->info_handler     = g_signal_connect(session, "show-info",  G_CALLBACK(on_session_show_info),  req);
    req->error_handler    = g_signal_connect(session, "show-error", G_CALLBACK(on_session_show_error), req);
    req->completed_handler = g_signal_connect(session, "completed", G_CALLBACK(on_session_completed),  req);

    polkit_agent_session_initiate(session);
    return true;
}

void polkit_agent_session_feed(const char *cookie, const char *response) {
    PolkitRequest *req = find_request(cookie);
    if (!req || !req->session) {
        g_warning("[polkit-agent] session_feed: no active session for cookie");
        return;
    }
    polkit_agent_session_response(req->session, response);
}

void polkit_agent_cancel_request(const char *cookie) {
    PolkitRequest *req = find_request(cookie);
    if (!req) return;

    GTask *task = req->task;
    req->task = NULL;

    release_request(req, true /* cancel session */);

    if (task) {
        g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_CANCELLED,
                                "polkit: authentication cancelled by user");
        g_object_unref(task);
    }
}
