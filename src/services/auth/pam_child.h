#pragma once
#include <stdint.h>

// Run the PAM conversation in the child process.
// Blocks until pam_authenticate + pam_acct_mgmt complete.
// Writes prompt/result frames to write_fd, reads responses from read_fd.
// Call immediately after fork(); do NOT return to the caller — exits via _exit().
//
// service: PAM service name (e.g. "zig-shell-lock"); falls back to "login" if NULL.
// user:    username (e.g. result of getlogin()); uses getlogin() if NULL.
void pam_child_run(int write_fd, int read_fd, const char *service, const char *user);

// Add a GLib IO watch on read_fd (child's write end, from parent's view).
// When data is available, calls zig_auth_on_child_data(conversation_id, read_fd).
// Returns the GSource tag (non-zero on success) for removal via g_source_remove().
unsigned int pam_io_watch_add(int read_fd, uint64_t conversation_id);
