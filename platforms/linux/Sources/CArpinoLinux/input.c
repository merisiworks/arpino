#define _GNU_SOURCE /* dup3 */
#include "arpino_linux.h"

#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

uint64_t arpino_now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

int arpino_poll(struct pollfd *descriptors, int count, uint64_t wait) {
    struct timespec t = {.tv_sec = (time_t)(wait / 1000000000u), .tv_nsec = (long)(wait % 1000000000u)};
    int result = ppoll(descriptors, (nfds_t)count, wait == UINT64_MAX ? NULL : &t, NULL);
    return result < 0 && errno != EINTR ? -errno : 0;
}

/* ---- evdev ----------------------------------------------------------- */

/* The evdev and uinput calls give up when a signal arrives while another
   call has the device. They have done nothing then, so they are repeated. */
static int call(int fd, unsigned long request, void *argument) {
    int result;
    do result = ioctl(fd, request, argument); while (result < 0 && errno == EINTR);
    return result < 0 ? -errno : result;
}

static int set_clock(int fd) {
    int clock = CLOCK_MONOTONIC;
    int error = call(fd, EVIOCSCLOCKID, &clock);
    if (error >= 0) return fd;
    close(fd);
    return error;
}

int arpino_input_open(const char *path) {
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    return fd < 0 ? -errno : set_clock(fd);
}

int arpino_input_is_there(int fd) {
    struct pollfd device = {.fd = fd};
    int found;
    do found = poll(&device, 1, 0); while (found < 0 && errno == EINTR);
    return found == 0;
}

int arpino_input_describe(int fd, ArpinoDeviceInfo *info) {
    memset(info, 0, sizeof *info);
    if (ioctl(fd, EVIOCGNAME(sizeof info->name - 1), info->name) < 0 && errno == ENODEV)
        return -ENODEV;
    ioctl(fd, EVIOCGPHYS(sizeof info->phys - 1), info->phys);
    if (ioctl(fd, EVIOCGBIT(EV_KEY, sizeof info->keys), info->keys) < 0) return -errno;
    ioctl(fd, EVIOCGBIT(EV_REL, sizeof info->rel), info->rel);
    ioctl(fd, EVIOCGBIT(EV_ABS, sizeof info->abs), info->abs);
    return 0;
}

/* The kernel refuses a mask whose size is not a multiple of its word. */
typedef struct { uint64_t words[KEY_CNT / 64]; } Mask;

static int set_mask(int fd, uint32_t type, const Mask *mask, uint32_t count) {
    uint32_t bytes = (count + 63) / 64 * 8;
    struct input_mask request = {.type = type, .codes_size = bytes, .codes_ptr = (uintptr_t)mask->words};
    int result = call(fd, EVIOCSMASK, &request);
    return result < 0 ? result : 0;
}

static int mask_all_but_keys(int fd, const Mask *relative) {
    static const Mask none;
    int failed = set_mask(fd, EV_REL, relative, REL_CNT);
    if (!failed) failed = set_mask(fd, EV_ABS, &none, ABS_CNT);
    if (!failed) failed = set_mask(fd, EV_MSC, &none, MSC_CNT);
    if (!failed) failed = set_mask(fd, EV_LED, &none, LED_CNT);
    return failed;
}

int arpino_input_filter(int fd, int pointer) {
    Mask relative = {{0}};
    if (pointer)
        relative.words[0] = 1u << REL_HWHEEL | 1u << REL_WHEEL | 1u << REL_WHEEL_HI_RES | 1u << REL_HWHEEL_HI_RES;
    return mask_all_but_keys(fd, &relative);
}

int arpino_input_is_wheel(uint16_t code) {
    return code == REL_WHEEL || code == REL_HWHEEL || code == REL_WHEEL_HI_RES || code == REL_HWHEEL_HI_RES;
}

int arpino_input_open_state(int fd) {
    static const Mask none;
    char path[40];
    snprintf(path, sizeof path, "/proc/self/fd/%d", fd);
    int state = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (state < 0) state = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (state < 0) return -errno;
    /* It is never read, so nothing needs to wait on it. If this fails, old
       events pile up to the kernel's limit and are dropped: no harm. */
    if (mask_all_but_keys(state, &none) == 0) (void)set_mask(state, EV_KEY, &none, KEY_CNT);
    return state;
}

int arpino_input_open_view(int fd) {
    static const Mask none;
    char path[40];
    snprintf(path, sizeof path, "/proc/self/fd/%d", fd);
    int view = arpino_input_open(path);
    if (view >= 0) (void)mask_all_but_keys(view, &none);
    return view;
}

int arpino_input_read(int fd, ArpinoInputEvent *events, int max) {
    struct input_event raw[64];
    if (max > 64) max = 64;
    ssize_t got = read(fd, raw, sizeof raw[0] * (size_t)max);
    if (got < 0) return errno == EAGAIN || errno == EINTR ? 0 : -errno;
    if (got == 0) return -ENODEV;
    int count = (int)(got / (ssize_t)sizeof raw[0]);
    for (int i = 0; i < count; i++) {
        events[i].type = raw[i].type;
        events[i].code = raw[i].code;
        events[i].value = raw[i].value;
        events[i].ns = (uint64_t)raw[i].input_event_sec * 1000000000u
            + (uint64_t)raw[i].input_event_usec * 1000u;
    }
    explicit_bzero(raw, sizeof raw[0] * (size_t)count); /* what was typed */
    return count;
}

int arpino_input_grab(int fd, int grab) {
    int result = call(fd, EVIOCGRAB, (void *)(uintptr_t)(grab ? 1 : 0));
    return result < 0 ? result : 0;
}

int arpino_input_revoke(int fd) {
    int result = call(fd, EVIOCREVOKE, NULL);
    return result < 0 ? result : 0;
}

int arpino_input_held(int fd, uint8_t keys[ARPINO_KEY_BYTES]) {
    memset(keys, 0, ARPINO_KEY_BYTES);
    int result = call(fd, EVIOCGKEY(ARPINO_KEY_BYTES), keys);
    return result < 0 ? result : 0;
}

int arpino_input_complete_release(int fd, uint16_t code) {
    struct input_event raw[4];
    memset(raw, 0, sizeof raw);
    raw[0].type = raw[2].type = EV_KEY;
    raw[0].code = raw[2].code = code;
    raw[0].value = 1;
    raw[1].type = raw[3].type = EV_SYN;
    ssize_t wrote;
    do wrote = write(fd, raw, sizeof raw); while (wrote < 0 && errno == EINTR);
    return wrote < 0 ? -errno : wrote == sizeof raw ? 0 : -EIO;
}

/* ---- uinput ---------------------------------------------------------- */

static int give_up(int fd) {
    int error = -errno;
    close(fd);
    return error;
}

static int uinput_create(int fd, const char *name, const char *phys) {
    /* Another number for each device, so that KWin's news of an earlier one
       with the same node is never taken for news of this one. */
    static _Atomic uint16_t made;
    const uint16_t product = (uint16_t)(getpid() + ++made);
    struct uinput_setup setup = {.id = {.bustype = BUS_VIRTUAL, .vendor = 0x4150, .product = product, .version = 1}};
    snprintf(setup.name, sizeof setup.name, "%s", name);
    if (ioctl(fd, UI_SET_PHYS, phys) < 0 || ioctl(fd, UI_DEV_SETUP, &setup) < 0
        || ioctl(fd, UI_DEV_CREATE) < 0)
        return give_up(fd);
    return fd;
}

static int uinput_open(void) {
    int fd = open("/dev/uinput", O_RDWR | O_NONBLOCK | O_CLOEXEC);
    return fd < 0 ? -errno : fd;
}

int arpino_uinput_keyboard(const char *name, const char *phys, const uint16_t *codes, int count) {
    int fd = uinput_open();
    if (fd < 0) return fd;
    int failed = ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0;
    for (int i = 0; i < count && !failed; i++) failed = ioctl(fd, UI_SET_KEYBIT, (int)codes[i]) < 0;
    return failed ? give_up(fd) : uinput_create(fd, name, phys);
}

int arpino_uinput_pointer(const char *name, const char *phys, int allow_shift) {
    static const int wheels[] = {REL_WHEEL, REL_HWHEEL, REL_WHEEL_HI_RES, REL_HWHEEL_HI_RES};
    int fd = uinput_open();
    if (fd < 0) return fd;
    int failed = ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0 || ioctl(fd, UI_SET_EVBIT, EV_REL) < 0
        || ioctl(fd, UI_SET_EVBIT, EV_ABS) < 0;
    for (int b = BTN_LEFT; b <= BTN_EXTRA && !failed; b++) failed = ioctl(fd, UI_SET_KEYBIT, b) < 0;
    /* Keep Shift and both edges of the range click on one ordered stream. */
    if (allow_shift && !failed) failed = ioctl(fd, UI_SET_KEYBIT, KEY_LEFTSHIFT) < 0;
    for (int i = 0; i < 4 && !failed; i++) failed = ioctl(fd, UI_SET_RELBIT, wheels[i]) < 0;
    for (int axis = ABS_X; axis <= ABS_Y && !failed; axis++) {
        struct uinput_abs_setup setup = {.code = (uint16_t)axis, .absinfo = {.maximum = 65535}};
        failed = ioctl(fd, UI_ABS_SETUP, &setup) < 0;
    }
    return failed ? give_up(fd) : uinput_create(fd, name, phys);
}

int arpino_uinput_write(int fd, const ArpinoInputEvent *events, int count) {
    struct input_event raw[32];
    if (count < 0 || count > 32) return -EINVAL;
    memset(raw, 0, sizeof raw);
    for (int i = 0; i < count; i++) {
        raw[i].type = events[i].type;
        raw[i].code = events[i].code;
        raw[i].value = events[i].value;
    }
    size_t size = sizeof raw[0] * (size_t)count;
    ssize_t wrote;
    do wrote = write(fd, raw, size); while (wrote < 0 && errno == EINTR);
    if (wrote < 0) return -errno;
    return (size_t)wrote == size ? 0 : -EIO;
}

int arpino_uinput_destroy(int fd) {
    int result = call(fd, UI_DEV_DESTROY, NULL);
    return result < 0 ? result : 0;
}

int arpino_duplicate(int fd) {
    int copy = fcntl(fd, F_DUPFD_CLOEXEC, 3);
    return copy < 0 ? -errno : copy;
}

int arpino_disconnect(int fd) {
    int nothing = open("/dev/null", O_RDWR | O_CLOEXEC);
    if (nothing < 0) return -errno;
    int result = dup3(nothing, fd, O_CLOEXEC) < 0 ? -errno : 0;
    close(nothing);
    return result;
}

int arpino_uinput_node(int fd, char *path, size_t size) {
    char sys[64] = {0}, folder[160];
    if (ioctl(fd, UI_GET_SYSNAME(sizeof sys - 1), sys) < 0) return -errno;
    snprintf(folder, sizeof folder, "/sys/devices/virtual/input/%s", sys);
    for (int n = 0; n < 1024; n++) {
        char probe[200];
        struct stat info;
        snprintf(probe, sizeof probe, "%s/event%d", folder, n);
        if (stat(probe, &info) == 0) {
            snprintf(path, size, "/dev/input/event%d", n);
            return 0;
        }
    }
    return -ENOENT;
}

/* ---- Files ----------------------------------------------------------- */

int arpino_lock_file(const char *path) {
    int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) return -errno;
    if (flock(fd, LOCK_EX | LOCK_NB) < 0) {
        int error = -errno;
        close(fd);
        return error;
    }
    return fd;
}
