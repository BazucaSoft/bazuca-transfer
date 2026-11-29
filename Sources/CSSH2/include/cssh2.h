#ifndef CSSH2_H
#define CSSH2_H

#include "libssh2.h"
#include "libssh2_sftp.h"

/// Resolves `host` and opens a blocking TCP socket, giving up after
/// `timeout_ms`. Returns the fd, or -1 with `error` filled in.
int ct_tcp_connect(const char *host, int port, int timeout_ms, char *error, int error_len);

/// Password authentication through "keyboard-interactive" (answers every prompt with `password`).
int ct_ssh_auth_kbdint(LIBSSH2_SESSION *session, const char *user, const char *password);

/// Tries every identity in the running ssh-agent. Returns 0 on success.
int ct_ssh_auth_agent(LIBSSH2_SESSION *session, const char *user);

/// Checks the session's host key against OpenSSH known_hosts files.
/// Returns LIBSSH2_KNOWNHOST_CHECK_MATCH / _MISMATCH / _NOTFOUND / _FAILURE.
int ct_knownhost_check(LIBSSH2_SESSION *session, const char *host, int port,
                       const char *file1, const char *file2);

/// Appends the session's host key for host:port to `file` (OpenSSH format).
int ct_knownhost_add(LIBSSH2_SESSION *session, const char *host, int port, const char *file);

/// Human readable last session error.
const char *ct_ssh_last_error(LIBSSH2_SESSION *session);

#endif
