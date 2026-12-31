#define _GNU_SOURCE
#include "PortalPeer.h"
#include "Loupe.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

/* xdg-desktop-portal identifies a new client through /proc/PID/root. The
   listener blocks such access before opening any input device. Keep it that
   way. Give each portal session a clean exec with a private socket, no input
   descriptors or history and no video processing. Drop the connection when
   the listener goes away. No filesystem socket or discoverable bus service. */
enum { CONTROL = 3, SHORTCUT = 1, SHARE = 2 };
typedef struct { int kind; char preferred[96]; } Request;
typedef struct {
    int status;
    char label[128];
    ArpinoCastSource source;
    uint32_t node;
    uint64_t serial;
} Reply;

static int send_reply(const Reply *r, int remote) {
    struct iovec vector = { (void *)r, sizeof *r };
    struct msghdr m = { .msg_iov = &vector, .msg_iovlen = 1 };
    union { struct cmsghdr align; char bytes[CMSG_SPACE(sizeof(int))]; } control = {0};
    if (remote >= 0) {
        m.msg_control = control.bytes;
        m.msg_controllen = sizeof control.bytes;
        struct cmsghdr *c = CMSG_FIRSTHDR(&m);
        c->cmsg_level = SOL_SOCKET; c->cmsg_type = SCM_RIGHTS; c->cmsg_len = CMSG_LEN(sizeof(int));
        memcpy(CMSG_DATA(c), &remote, sizeof remote);
    }
    return sendmsg(CONTROL, &m, MSG_NOSIGNAL | MSG_DONTWAIT) == sizeof *r;
}

int arpino_portal_peer(void) {
    struct ucred owner;
    socklen_t len = sizeof owner;
    if (!geteuid() || getsockopt(CONTROL, SOL_SOCKET, SO_PEERCRED, &owner, &len) < 0 ||
        len != sizeof owner || owner.uid != geteuid() || owner.pid != getppid()) return 2;
    prctl(PR_SET_NAME, "arpino-portal", 0, 0, 0);
    Request req;
    if (recv(CONTROL, &req, sizeof req, MSG_TRUNC) != sizeof req || req.preferred[sizeof req.preferred-1]) return 2;
    PortalShare *cast = NULL;
    PortalShortcut *pause = NULL;
    if (req.kind == SHORTCUT) pause = shortcut_open(*req.preferred ? req.preferred : NULL);
    else if (req.kind == SHARE) cast = share_open();
    if (!cast && !pause) return 1;

    char last[128] = "";
    for (;;) {
        int fd = -1, events = 0, remote = -1;
        uint64_t deadline = UINT64_MAX;
        const char *label = "";
        Reply r = {0};
        if (cast) r.status = share_process(cast, &r.source, &remote, &r.node, &r.serial);
        else r.status = shortcut_process(pause, &label);
        if (r.status || strcmp(last, label)) {
            if (strlen(label) >= sizeof r.label) break;
            strcpy(r.label, label);
            strcpy(last, label);
            int ok = send_reply(&r, remote);
            if (remote >= 0) close(remote);
            if (!ok || r.status < 0) break;
        }
        if ((cast ? share_poll_info(cast, &fd, &events, &deadline)
                  : shortcut_poll_info(pause, &fd, &events, &deadline)) < 0) break;
        struct pollfd fds[] = {{ CONTROL, POLLIN, 0 }, { fd, (short)events, 0 }};
        uint64_t now = arpino_now() / 1000;
        int wait = deadline <= now ? 0 : deadline - now > 60000000 ? -1 : (int)((deadline - now + 999) / 1000);
        if (poll(fds, 2, wait) < 0 && errno != EINTR) break;
        if (fds[0].revents) break;
    }
    if (cast) share_close(cast);
    if (pause) shortcut_close(pause);
    close(CONTROL);
    return 0;
}

extern char **environ;
static void *reap_peer(void *data) {
    pid_t pid = (pid_t)(intptr_t)data;
    while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
    return NULL;
}

static int launch(int kind, const char *preferred) {
    Request req = {.kind = kind};
    if (preferred) {
        if (!*preferred || strlen(preferred) >= sizeof req.preferred) return -1;
        strcpy(req.preferred, preferred);
    }
    int sockets[2];
    if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, sockets) < 0) return -1;
    pid_t pid;
    posix_spawn_file_actions_t files;
    posix_spawnattr_t attrs;
    sigset_t none;
    sigemptyset(&none);
    char *args[] = {"arpino-portal", "--portal-peer", NULL};
    int failure = 1;
    if (posix_spawn_file_actions_init(&files)) goto done;
    if (posix_spawnattr_init(&attrs)) goto files_done;
    failure = posix_spawn_file_actions_adddup2(&files, sockets[1], CONTROL)
        || posix_spawn_file_actions_addopen(&files, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        || posix_spawn_file_actions_addclosefrom_np(&files, CONTROL + 1)
        || posix_spawnattr_setsigmask(&attrs, &none)
        || posix_spawnattr_setflags(&attrs, POSIX_SPAWN_SETSIGMASK)
        || posix_spawn(&pid, "/proc/self/exe", &files, &attrs, args, environ);
    posix_spawnattr_destroy(&attrs);
files_done:
    posix_spawn_file_actions_destroy(&files);
done:
    close(sockets[1]);
    if (failure) { close(sockets[0]); return -1; }
    pthread_t reaper;
    if (pthread_create(&reaper, NULL, reap_peer, (void *)(intptr_t)pid)) {
        close(sockets[0]); reap_peer((void *)(intptr_t)pid); return -1;
    }
    pthread_detach(reaper);
    if (send(sockets[0], &req, sizeof req, MSG_NOSIGNAL) != sizeof req) { close(sockets[0]); return -1; }
    return sockets[0];
}

static int receive(int socket, Reply *r, int *remote) {
    struct iovec vector = {r, sizeof *r};
    union { struct cmsghdr align; char bytes[CMSG_SPACE(sizeof(int))]; } control = {0};
    struct msghdr m = {.msg_iov = &vector, .msg_iovlen = 1,
                       .msg_control = control.bytes, .msg_controllen = sizeof control.bytes};
    ssize_t n = recvmsg(socket, &m, MSG_DONTWAIT | MSG_CMSG_CLOEXEC);
    if (n < 0 && (errno == EAGAIN || errno == EINTR)) return 0;
    if (n <= 0) return -ENOTCONN;
    int fd = -1, malformed = m.msg_flags & (MSG_TRUNC | MSG_CTRUNC);
    for (struct cmsghdr *c = CMSG_FIRSTHDR(&m); c; c = CMSG_NXTHDR(&m, c)) {
        if (c->cmsg_level != SOL_SOCKET || c->cmsg_type != SCM_RIGHTS) continue;
        size_t size = c->cmsg_len - CMSG_LEN(0);
        for (size_t i = 0; i + sizeof(int) <= size; i += sizeof(int)) {
            int candidate;
            memcpy(&candidate, CMSG_DATA(c) + i, sizeof candidate);
            if (fd >= 0) { close(candidate); malformed = 1; }
            else fd = candidate;
        }
    }
    if (malformed || n != sizeof *r || r->label[sizeof r->label-1] || (fd >= 0 && (!remote || r->status != 1))) {
        if (fd >= 0) close(fd);
        return -EIO;
    }
    if (remote) *remote = fd;
    return r->status < 0 ? r->status : 1;
}

struct ArpinoPause { int channel; char label[128]; };
ArpinoPause *arpino_pause_open(const char *preferred) {
    ArpinoPause *p = calloc(1, sizeof *p);
    if (p && (p->channel = launch(SHORTCUT, preferred)) < 0) { free(p); return NULL; }
    return p;
}

void arpino_pause_close(ArpinoPause *p) {
    if (p) { close(p->channel); free(p); }
}

int arpino_pause_poll_info(ArpinoPause *p, int *fd, int *events, uint64_t *deadline) {
    *fd = p->channel; *events = POLLIN; *deadline = UINT64_MAX;
    return 0;
}

int arpino_pause_process(ArpinoPause *p, const char **label) {
    Reply r;
    int got = receive(p->channel, &r, NULL);
    if (got < 0) return got;
    if (got) strcpy(p->label, r.label);
    *label = p->label;
    return got ? r.status : 0;
}

struct ArpinoCast {
    int channel;
    ArpinoCastSource source;
    uint64_t deadline;
    LoupeStream *stream;
};

ArpinoCast *arpino_cast_open(void) {
    ArpinoCast *p = calloc(1, sizeof *p);
    if (!p) return NULL;
    p->deadline = UINT64_MAX;
    if ((p->channel = launch(SHARE, NULL)) < 0) { free(p); return NULL; }
    return p;
}

void arpino_cast_close(ArpinoCast *p) {
    if (!p) return;
    close(p->channel);
    loupe_stream_destroy(p->stream);
    free(p);
}

int arpino_cast_poll_info(ArpinoCast *p, int *fd, int *events, int *video, uint64_t *deadline) {
    *fd = p->channel; *events = POLLIN; *deadline = p->deadline;
    *video = p->stream ? loupe_stream_fd(p->stream) : -1;
    return p->stream && *video < 0 ? -EIO : 0;
}

int arpino_cast_process(ArpinoCast *p, ArpinoCastSource *source) {
    Reply r;
    int remote = -1;
    int got = receive(p->channel, &r, &remote);
    if (got < 0) return got;
    if (got) {
        if (remote < 0) return -EIO;
        if (p->stream) { close(remote); return -EIO; }
        p->stream = loupe_stream_connect(remote, r.node, r.serial);
        if (!p->stream) return -EIO;
        p->source = r.source;
        p->deadline = arpino_now() / 1000 + 10000000;
    }
    if (!p->stream) return 0;
    int status = loupe_stream_process(p->stream);
    if (status == 1) { p->deadline = UINT64_MAX; *source = p->source; }
    return arpino_now() / 1000 >= p->deadline ? -ETIMEDOUT : status;
}

int arpino_cast_select(ArpinoCast *p, const ArpinoCastRegion *region) {
    return p->stream ? loupe_stream_select(p->stream, region) : -ENOTCONN;
}
const uint8_t *arpino_cast_pixels(ArpinoCast *p, uint64_t *when) {
    return p->stream ? loupe_stream_pixels(p->stream, when) : NULL;
}
