#include "cssh2.h"

#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

int ct_tcp_connect(const char *host, int port, int timeout_ms, char *error, int error_len) {
    struct addrinfo hints = {0}, *res = NULL, *ai;
    char service[16];
    snprintf(service, sizeof service, "%d", port);
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    int rc = getaddrinfo(host, service, &hints, &res);
    if (rc != 0) {
        snprintf(error, error_len, "Couldn’t find the server “%s” (%s).", host, gai_strerror(rc));
        return -1;
    }
    int fd = -1;
    for (ai = res; ai; ai = ai->ai_next) {
        fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
        if (fd < 0) continue;
        int on = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
        // Non-blocking connect so we can time out, then back to blocking.
        int flags = fcntl(fd, F_GETFL, 0);
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        rc = connect(fd, ai->ai_addr, ai->ai_addrlen);
        if (rc < 0 && errno == EINPROGRESS) {
            struct pollfd pfd = { fd, POLLOUT, 0 };
            rc = poll(&pfd, 1, timeout_ms);
            if (rc == 1) {
                int err = 0; socklen_t len = sizeof err;
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len);
                rc = err == 0 ? 0 : -1;
                errno = err;
            } else {
                if (rc == 0) errno = ETIMEDOUT;
                rc = -1;
            }
        }
        if (rc == 0) {
            fcntl(fd, F_SETFL, flags);
            break;
        }
        snprintf(error, error_len, "Couldn’t connect to %s:%d (%s).", host, port, strerror(errno ? errno : ETIMEDOUT));
        close(fd);
        fd = -1;
    }
    freeaddrinfo(res);
    return fd;
}

static void kbdint_response(const char *name, int name_len, const char *instruction, int instruction_len,
                            int num_prompts, const LIBSSH2_USERAUTH_KBDINT_PROMPT *prompts,
                            LIBSSH2_USERAUTH_KBDINT_RESPONSE *responses, void **abstract) {
    (void)name; (void)name_len; (void)instruction; (void)instruction_len; (void)prompts;
    const char *password = (const char *)*abstract;
    for (int i = 0; i < num_prompts; i++) {
        responses[i].text = strdup(password ? password : "");
        responses[i].length = (unsigned int)strlen(responses[i].text);
    }
}

int ct_ssh_auth_kbdint(LIBSSH2_SESSION *session, const char *user, const char *password) {
    void **abstract = libssh2_session_abstract(session);
    void *previous = *abstract;
    *abstract = (void *)password;
    int rc = libssh2_userauth_keyboard_interactive_ex(session, user, (unsigned int)strlen(user), kbdint_response);
    *abstract = previous;
    return rc;
}

int ct_ssh_auth_agent(LIBSSH2_SESSION *session, const char *user) {
    LIBSSH2_AGENT *agent = libssh2_agent_init(session);
    if (!agent) return -1;
    int result = -1;
    if (libssh2_agent_connect(agent) == 0 && libssh2_agent_list_identities(agent) == 0) {
        struct libssh2_agent_publickey *identity = NULL, *prev = NULL;
        while (libssh2_agent_get_identity(agent, &identity, prev) == 0) {
            if (libssh2_agent_userauth(agent, user, identity) == 0) { result = 0; break; }
            prev = identity;
        }
        libssh2_agent_disconnect(agent);
    }
    libssh2_agent_free(agent);
    return result;
}

const char *ct_ssh_last_error(LIBSSH2_SESSION *session) {
    char *message = NULL;
    int len = 0;
    libssh2_session_last_error(session, &message, &len, 0);
    return message ? message : "Unknown SSH error";
}

static int keytype_mask(int hostkey_type) {
    switch (hostkey_type) {
    case LIBSSH2_HOSTKEY_TYPE_RSA: return LIBSSH2_KNOWNHOST_KEY_SSHRSA;
    case LIBSSH2_HOSTKEY_TYPE_DSS: return LIBSSH2_KNOWNHOST_KEY_SSHDSS;
    case LIBSSH2_HOSTKEY_TYPE_ECDSA_256: return LIBSSH2_KNOWNHOST_KEY_ECDSA_256;
    case LIBSSH2_HOSTKEY_TYPE_ECDSA_384: return LIBSSH2_KNOWNHOST_KEY_ECDSA_384;
    case LIBSSH2_HOSTKEY_TYPE_ECDSA_521: return LIBSSH2_KNOWNHOST_KEY_ECDSA_521;
    case LIBSSH2_HOSTKEY_TYPE_ED25519: return LIBSSH2_KNOWNHOST_KEY_ED25519;
    default: return LIBSSH2_KNOWNHOST_KEY_UNKNOWN;
    }
}

int ct_knownhost_check(LIBSSH2_SESSION *session, const char *host, int port,
                       const char *file1, const char *file2) {
    size_t len = 0;
    int type = 0;
    const char *key = libssh2_session_hostkey(session, &len, &type);
    if (!key) return LIBSSH2_KNOWNHOST_CHECK_FAILURE;
    LIBSSH2_KNOWNHOSTS *hosts = libssh2_knownhost_init(session);
    if (!hosts) return LIBSSH2_KNOWNHOST_CHECK_FAILURE;
    if (file1) libssh2_knownhost_readfile(hosts, file1, LIBSSH2_KNOWNHOST_FILE_OPENSSH);
    if (file2) libssh2_knownhost_readfile(hosts, file2, LIBSSH2_KNOWNHOST_FILE_OPENSSH);
    struct libssh2_knownhost *found = NULL;
    int rc = libssh2_knownhost_checkp(hosts, host, port, key, len,
                                      LIBSSH2_KNOWNHOST_TYPE_PLAIN | LIBSSH2_KNOWNHOST_KEYENC_RAW | keytype_mask(type),
                                      &found);
    libssh2_knownhost_free(hosts);
    return rc;
}

int ct_knownhost_add(LIBSSH2_SESSION *session, const char *host, int port, const char *file) {
    size_t len = 0;
    int type = 0;
    const char *key = libssh2_session_hostkey(session, &len, &type);
    if (!key) return -1;
    LIBSSH2_KNOWNHOSTS *hosts = libssh2_knownhost_init(session);
    if (!hosts) return -1;
    libssh2_knownhost_readfile(hosts, file, LIBSSH2_KNOWNHOST_FILE_OPENSSH);
    char name[512];
    if (port == 22) snprintf(name, sizeof name, "%s", host);
    else snprintf(name, sizeof name, "[%s]:%d", host, port);
    int rc = libssh2_knownhost_addc(hosts, name, NULL, key, len, "Bazuca Transfer", 15,
                                    LIBSSH2_KNOWNHOST_TYPE_PLAIN | LIBSSH2_KNOWNHOST_KEYENC_RAW | keytype_mask(type),
                                    NULL);
    if (rc == 0) rc = libssh2_knownhost_writefile(hosts, file, LIBSSH2_KNOWNHOST_FILE_OPENSSH);
    libssh2_knownhost_free(hosts);
    return rc;
}
