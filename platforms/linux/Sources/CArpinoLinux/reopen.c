#define _GNU_SOURCE
#include "arpino_linux.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

/* The ordinary flock decides who may listen, including across upgrades.
   This optional socket just hands a second launch on the same Wayland
   desktop to the owner. No commands, arguments or paths are accepted.
   The abstract address vanishes when the owner exits, even after SIGKILL. */
static int open_endpoint(int server) {
    const char *runtime = getenv("XDG_RUNTIME_DIR"), *display = getenv("WAYLAND_DISPLAY");
    if (!runtime || !*runtime || getenv("WAYLAND_SOCKET")) return -1;
    if (!display || !*display) display = "wayland-0";
    int dir = open(runtime, O_PATH | O_DIRECTORY | O_CLOEXEC);
    if (dir < 0) return -1;
    struct stat desktop;
    int found = fstatat(dir, display, &desktop, AT_SYMLINK_NOFOLLOW);
    close(dir);
    if (found || !S_ISSOCK(desktop.st_mode) || desktop.st_uid != geteuid()) return -1;
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    int length = snprintf(address.sun_path + 1, sizeof address.sun_path - 1, "works.merisi.arpino.%u.%llu.%llu",
                          (unsigned)geteuid(), (unsigned long long)desktop.st_dev, (unsigned long long)desktop.st_ino);
    if (length < 0 || (size_t)length >= sizeof address.sun_path - 1) return -1;
    socklen_t size = offsetof(struct sockaddr_un, sun_path) + 1 + length;
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (fd < 0) return -1;
    if (server ? (bind(fd, (struct sockaddr *)&address, size) == 0 && listen(fd, 4) == 0)
               : connect(fd, (struct sockaddr *)&address, size) == 0) return fd;
    close(fd);
    return -1;
}

static pid_t peer(int fd) {
    struct ucred owner;
    socklen_t size = sizeof owner;
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &owner, &size) || size != sizeof owner ||
        owner.uid != geteuid() || owner.pid <= 1 || owner.pid == getpid()) return -1;
    return owner.pid;
}

int arpino_reopen_listen(void) { return open_endpoint(1); }

int arpino_reopen_take(int listener) {
    int fd = accept4(listener, NULL, NULL, SOCK_CLOEXEC | SOCK_NONBLOCK);
    if (fd < 0) return errno == EINTR ? -EAGAIN : -errno;
    pid_t pid = peer(fd);
    char path[64];
    snprintf(path, sizeof path, "/proc/%d/exe", (int)pid);
    struct stat self, other;
    if (pid > 1 && stat("/proc/self/exe", &self) == 0 && stat(path, &other) == 0 &&
        self.st_dev == other.st_dev && self.st_ino == other.st_ino) return fd;
    close(fd);
    return -EAGAIN;
}

int arpino_reopen_guide(void) {
    int fd = open_endpoint(0);
    if (fd < 0) return 0;
    struct pollfd watch = {.fd = fd, .events = POLLIN};
    char reply;
    int shown = peer(fd) > 1 && poll(&watch, 1, 700) > 0 && recv(fd, &reply, 1, MSG_DONTWAIT) == 1 && reply == 1;
    close(fd);
    return shown;
}
