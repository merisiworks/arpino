#define _GNU_SOURCE
#include "arpino_linux.h"

#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/inotify.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/signalfd.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static struct rlimit coreLimit; /* what programs started from here get */
static int coreLimitIsKnown;

int arpino_forbid_dumps(void) {
    if (prctl(PR_SET_DUMPABLE, 0, 0, 0, 0) < 0) return -errno;
    coreLimitIsKnown = getrlimit(RLIMIT_CORE, &coreLimit) == 0;
    struct rlimit none = {.rlim_cur = 0, .rlim_max = coreLimitIsKnown ? coreLimit.rlim_max : 0};
    return setrlimit(RLIMIT_CORE, &none) < 0 ? -errno : 0;
}

int arpino_event_open(void) {
    int fd = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
    return fd < 0 ? -errno : fd;
}

void arpino_event_set(int fd) {
    uint64_t one = 1;
    ssize_t ignored = write(fd, &one, sizeof one);
    (void)ignored;
}

void arpino_event_clear(int fd) {
    uint64_t count;
    ssize_t ignored = read(fd, &count, sizeof count);
    (void)ignored;
}

int arpino_signal_open(void) {
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, SIGTERM);
    sigaddset(&set, SIGINT);
    sigaddset(&set, SIGHUP);
    int error = pthread_sigmask(SIG_BLOCK, &set, NULL);
    if (error) return -error;
    int fd = signalfd(-1, &set, SFD_CLOEXEC | SFD_NONBLOCK);
    return fd < 0 ? -errno : fd;
}

int arpino_signal_take(int fd) {
    struct signalfd_siginfo info;
    return read(fd, &info, sizeof info) == sizeof info ? (int)info.ssi_signo : 0;
}

int arpino_watch_open(const char *folder, int devices) {
    int fd = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
    if (fd < 0) return -errno;
    // A first Settings save links a finished temporary file into place.
    // The new config.json gets IN_CREATE. Only the temporary name gets
    // IN_CLOSE_WRITE, and there is no rename in this case.
    uint32_t mask = devices ? IN_CREATE | IN_ATTRIB | IN_DELETE
                            : IN_CREATE | IN_CLOSE_WRITE | IN_MOVED_TO | IN_DELETE |
                              IN_MOVED_FROM | IN_DELETE_SELF | IN_MOVE_SELF;
    if (inotify_add_watch(fd, folder, mask | IN_ONLYDIR | IN_DONT_FOLLOW) < 0) {
        int error = -errno;
        close(fd);
        return error;
    }
    return fd;
}

int arpino_watch_read(int fd, char *names, int *isNew, int max) {
    char buffer[8192] __attribute__((aligned(__alignof__(struct inotify_event))));
    int count = 0;
    ssize_t got = read(fd, buffer, sizeof buffer);
    if (got < 0) return errno == EAGAIN || errno == EINTR ? 0 : -errno;
    for (char *at = buffer; at < buffer + got;) {
        const struct inotify_event *event = (const struct inotify_event *)at;
        at += sizeof *event + event->len;
        if (event->mask & IN_Q_OVERFLOW) return -EOVERFLOW;
        if (event->mask & (IN_DELETE_SELF | IN_MOVE_SELF | IN_IGNORED)) return -ENOENT;
        if (event->len == 0) continue;
        if (count == max) return -EOVERFLOW;
        isNew[count] = (event->mask & IN_CREATE) != 0;
        snprintf(names + 256 * count++, 256, "%s", event->name);
    }
    return count;
}

static void *reap(void *pid) {
    waitpid((pid_t)(intptr_t)pid, NULL, 0);
    return NULL;
}

int arpino_open_folder(const char *path) {
    /* The child must not inherit the blocked signals. */
    posix_spawnattr_t attributes;
    sigset_t none;
    sigemptyset(&none);
    posix_spawnattr_init(&attributes);
    posix_spawnattr_setsigmask(&attributes, &none);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSID);
    char *arguments[] = {"xdg-open", (char *)path, NULL};
    pid_t pid;
    /* It may write core files as usual. This process still may not: it is
       marked as not dumpable. */
    struct rlimit own;
    int lifted = coreLimitIsKnown && getrlimit(RLIMIT_CORE, &own) == 0 && setrlimit(RLIMIT_CORE, &coreLimit) == 0;
    int error = posix_spawnp(&pid, "xdg-open", NULL, &attributes, arguments, environ);
    if (lifted) setrlimit(RLIMIT_CORE, &own);
    posix_spawnattr_destroy(&attributes);
    if (error) return -error;
    pthread_t thread;
    if (pthread_create(&thread, NULL, reap, (void *)(intptr_t)pid) == 0) pthread_detach(thread);
    return 0;
}
