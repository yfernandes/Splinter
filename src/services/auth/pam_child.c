#include "pam_child.h"

#include <errno.h>
#include <glib.h>
#include <security/pam_appl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// ---------------------------------------------------------------------------
// Zig callback declared by service.zig — called on the GLib main-loop thread.
// ---------------------------------------------------------------------------
extern void zig_auth_on_child_data(uint64_t conversation_id, int read_fd);

// ---------------------------------------------------------------------------
// Wire helpers (all LE, same spec as proto.zig).
// ---------------------------------------------------------------------------

static int write_all(int fd, const void *buf, size_t n) {
    const unsigned char *p = buf;
    while (n > 0) {
        ssize_t r = write(fd, p, n);
        if (r <= 0) return -1;
        p += r;
        n -= (size_t)r;
    }
    return 0;
}

static int read_all(int fd, void *buf, size_t n) {
    unsigned char *p = buf;
    while (n > 0) {
        ssize_t r = read(fd, p, n);
        if (r <= 0) return -1;
        p += r;
        n -= (size_t)r;
    }
    return 0;
}

static int write_u8(int fd, uint8_t v) { return write_all(fd, &v, 1); }

static int write_u32le(int fd, uint32_t v) {
    uint8_t b[4] = {(uint8_t)(v), (uint8_t)(v >> 8), (uint8_t)(v >> 16), (uint8_t)(v >> 24)};
    return write_all(fd, b, 4);
}

static int write_i32le(int fd, int32_t v) { return write_u32le(fd, (uint32_t)v); }

static int read_u32le(int fd, uint32_t *out) {
    uint8_t b[4];
    if (read_all(fd, b, 4) < 0) return -1;
    *out = (uint32_t)b[0] | ((uint32_t)b[1] << 8) | ((uint32_t)b[2] << 16) | ((uint32_t)b[3] << 24);
    return 0;
}

// ---------------------------------------------------------------------------
// PAM conversation state (lives only in child process).
// ---------------------------------------------------------------------------

typedef struct {
    int write_fd;
    int read_fd;
    uint32_t next_id;
} ChildConv;

// ---------------------------------------------------------------------------
// Write a prompt frame (kind=0).
// ---------------------------------------------------------------------------

static int send_prompt(ChildConv *cc, uint8_t style, const char *msg) {
    uint32_t id = cc->next_id++;
    uint32_t msg_len = msg ? (uint32_t)strlen(msg) : 0;
    if (write_u8(cc->write_fd, 0) < 0) return -1;    // kind=prompt
    if (write_u8(cc->write_fd, style) < 0) return -1;
    if (write_u32le(cc->write_fd, id) < 0) return -1;
    if (write_u32le(cc->write_fd, msg_len) < 0) return -1;
    if (msg_len > 0 && write_all(cc->write_fd, msg, msg_len) < 0) return -1;
    return (int)id;
}

// ---------------------------------------------------------------------------
// Write a result frame (kind=1).
// ---------------------------------------------------------------------------

static int send_result(ChildConv *cc, int ok, int pam_status, const char *msg) {
    uint32_t msg_len = msg ? (uint32_t)strlen(msg) : 0;
    if (write_u8(cc->write_fd, 1) < 0) return -1;  // kind=result
    if (write_u8(cc->write_fd, ok ? 1 : 0) < 0) return -1;
    if (write_i32le(cc->write_fd, pam_status) < 0) return -1;
    if (write_u32le(cc->write_fd, msg_len) < 0) return -1;
    if (msg_len > 0 && write_all(cc->write_fd, msg, msg_len) < 0) return -1;
    return 0;
}

// ---------------------------------------------------------------------------
// PAM conversation callback.
// ---------------------------------------------------------------------------

static int pam_conv_fn(int num_msg, const struct pam_message **msg,
                       struct pam_response **resp, void *appdata_ptr) {
    ChildConv *cc = appdata_ptr;
    if (num_msg <= 0 || num_msg > 32) return PAM_CONV_ERR;

    // Allocate response array — PAM frees it.
    struct pam_response *replies = calloc((size_t)num_msg, sizeof(*replies));
    if (!replies) return PAM_BUF_ERR;

    for (int i = 0; i < num_msg; i++) {
        const struct pam_message *m = msg[i];
        uint8_t style;
        int needs_response = 0;

        switch (m->msg_style) {
            case PAM_PROMPT_ECHO_OFF: style = 0; needs_response = 1; break;
            case PAM_PROMPT_ECHO_ON:  style = 1; needs_response = 1; break;
            case PAM_ERROR_MSG:       style = 2; break;
            case PAM_TEXT_INFO:       style = 3; break;
            default:
                free(replies);
                return PAM_CONV_ERR;
        }

        int id = send_prompt(cc, style, m->msg);
        if (id < 0) { free(replies); return PAM_CONV_ERR; }

        if (needs_response) {
            // Read response from parent: u32 id, u32 text_len, u8[text_len] text.
            uint32_t resp_id, text_len;
            if (read_u32le(cc->read_fd, &resp_id) < 0) { free(replies); return PAM_CONV_ERR; }
            if (read_u32le(cc->read_fd, &text_len) < 0) { free(replies); return PAM_CONV_ERR; }

            // PAM expects resp[i].resp to be malloc'd and will free it.
            if (text_len > 0) {
                char *text = malloc(text_len + 1);
                if (!text) { free(replies); return PAM_BUF_ERR; }
                if (read_all(cc->read_fd, text, text_len) < 0) {
                    // Zero and free before bailing.
                    memset(text, 0, text_len + 1);
                    free(text);
                    free(replies);
                    return PAM_CONV_ERR;
                }
                text[text_len] = '\0';
                replies[i].resp = text;
            }
            // resp_retcode stays 0 (success).
        }
    }

    *resp = replies;
    return PAM_SUCCESS;
}

// ---------------------------------------------------------------------------
// Child entry point — never returns, always _exit().
// ---------------------------------------------------------------------------

void pam_child_run(int write_fd, int read_fd, const char *service, const char *user) {
    // Close-on-exec was set on parent fds; only write_fd and read_fd are ours.
    // Close everything else to minimise leaked fds.
    int maxfd = (int)sysconf(_SC_OPEN_MAX);
    for (int fd = 3; fd < maxfd; fd++) {
        if (fd != write_fd && fd != read_fd) close(fd);
    }

    if (!service) service = "login";
    if (!user) user = getlogin();
    if (!user) user = "root";

    ChildConv cc = {.write_fd = write_fd, .read_fd = read_fd, .next_id = 0};
    struct pam_conv conv = {.conv = pam_conv_fn, .appdata_ptr = &cc};

    pam_handle_t *pamh = NULL;
    int status = pam_start(service, user, &conv, &pamh);
    if (status != PAM_SUCCESS) {
        send_result(&cc, 0, status, pam_strerror(pamh, status));
        _exit(1);
    }

    status = pam_authenticate(pamh, 0);
    if (status == PAM_SUCCESS) {
        status = pam_acct_mgmt(pamh, 0);
    }

    int ok = (status == PAM_SUCCESS);
    send_result(&cc, ok, status, ok ? NULL : pam_strerror(pamh, status));
    pam_end(pamh, status);
    _exit(ok ? 0 : 1);
}

// ---------------------------------------------------------------------------
// GLib IO watch — called on the main-loop thread when child writes data.
// ---------------------------------------------------------------------------

typedef struct {
    uint64_t conversation_id;
    int      read_fd;
} WatchData;

static gboolean on_child_readable(GIOChannel *channel, GIOCondition cond, gpointer user_data) {
    (void)channel;
    WatchData *wd = user_data;

    if (cond & (G_IO_HUP | G_IO_ERR | G_IO_NVAL)) {
        // Child exited or pipe broken — signal Zig with fd=-1 as sentinel.
        zig_auth_on_child_data(wd->conversation_id, -1);
        g_free(wd);
        return G_SOURCE_REMOVE;
    }

    if (cond & G_IO_IN) {
        zig_auth_on_child_data(wd->conversation_id, wd->read_fd);
    }

    return G_SOURCE_CONTINUE;
}

unsigned int pam_io_watch_add(int read_fd, uint64_t conversation_id) {
    WatchData *wd = g_new(WatchData, 1);
    wd->conversation_id = conversation_id;
    wd->read_fd         = read_fd;

    GIOChannel *ch = g_io_channel_unix_new(read_fd);
    g_io_channel_set_encoding(ch, NULL, NULL);
    g_io_channel_set_buffered(ch, FALSE);

    guint tag = g_io_add_watch(ch, G_IO_IN | G_IO_HUP | G_IO_ERR, on_child_readable, wd);
    g_io_channel_unref(ch);
    return (unsigned int)tag;
}
