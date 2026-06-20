#include <glib.h>

#include "log.h"
#include "shell.h"

enum {
    SHELL_LOG_ERR = 0,
    SHELL_LOG_WARN = 1,
    SHELL_LOG_INFO = 2,
    SHELL_LOG_DEBUG = 3,
};

static int shell_log_level_from_glib(GLogLevelFlags level) {
    if (level & (G_LOG_LEVEL_ERROR | G_LOG_LEVEL_CRITICAL)) return SHELL_LOG_ERR;
    if (level & G_LOG_LEVEL_WARNING) return SHELL_LOG_WARN;
    if (level & (G_LOG_LEVEL_MESSAGE | G_LOG_LEVEL_INFO)) return SHELL_LOG_INFO;
    if (level & G_LOG_LEVEL_DEBUG) return SHELL_LOG_DEBUG;
    return SHELL_LOG_INFO;
}

static char *shell_log_field_dup(const GLogField *field) {
    if (field->value == NULL) return NULL;
    if (field->length < 0) return g_strdup((const char *)field->value);
    return g_strndup((const char *)field->value, (gsize)field->length);
}

static GLogWriterOutput shell_glib_log_writer(
    GLogLevelFlags log_level,
    const GLogField *fields,
    gsize n_fields,
    gpointer user_data
) {
    (void)user_data;

    char *domain_owned = NULL;
    char *message_owned = NULL;

    for (gsize i = 0; i < n_fields; i++) {
        char *value = shell_log_field_dup(&fields[i]);
        if (value == NULL) continue;

        if (g_strcmp0(fields[i].key, "GLIB_DOMAIN") == 0) {
            g_free(domain_owned);
            domain_owned = value;
        } else if (g_strcmp0(fields[i].key, "MESSAGE") == 0) {
            g_free(message_owned);
            message_owned = value;
        } else {
            g_free(value);
        }
    }

    const char *domain = domain_owned != NULL ? domain_owned : "glib";
    const char *message = message_owned != NULL ? message_owned : "";
    zig_shell_log_from_c(shell_log_level_from_glib(log_level), domain, message);
    g_free(domain_owned);
    g_free(message_owned);

    return G_LOG_WRITER_HANDLED;
}

void shell_log_install(void) {
    g_log_writer_default_set_use_stderr(TRUE);
    g_log_set_writer_func(shell_glib_log_writer, NULL, NULL);
}
