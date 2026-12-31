// One pointer, plus only Left Shift for a range test, on nested-kwin.sh's
// private, hardware-free compositor only.
// This test helper is never built into, shipped with or launched by Arpino.
#define _GNU_SOURCE
#include <fcntl.h>
#include <libei.h>
#include <linux/input-event-codes.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>
#include <unistd.h>

#define EIS_PATH "/org/kde/KWin/EIS/RemoteDesktop"
#define EIS_IFACE "org.kde.KWin.EIS.RemoteDesktop"

static void require(int ok, const char *message) {
    if (!ok) {
        fprintf(stderr, "virtual click: %s\n", message);
        exit(1);
    }
}

// Bind to the unique bus owner of the exact --virtual KWin that the test
// launched. An ordinary user session or a replacement owner cannot qualify.
static const char *test_owner(sd_bus *bus, sd_bus_creds **creds) {
    const char *pid_text = getenv("ARPINO_TEST_KWIN_PID"), *socket = getenv("WAYLAND_DISPLAY");
    const char *owner = NULL;
    pid_t pid = 0;
    require(pid_text && socket && !strncmp(socket, "arpino-nested-", 14), "missing private desktop");
    require(sd_bus_get_name_creds(bus, "org.kde.KWin", SD_BUS_CREDS_PID | SD_BUS_CREDS_UNIQUE_NAME, creds) >= 0 &&
            sd_bus_creds_get_pid(*creds, &pid) >= 0 && pid > 1 &&
            sd_bus_creds_get_unique_name(*creds, &owner) >= 0, "cannot identify KWin");
    char path[64];
    snprintf(path, sizeof(path), "%d", pid);
    require(!strcmp(path, pid_text), "unexpected KWin owner");
    snprintf(path, sizeof(path), "/proc/%d/cmdline", pid);
    FILE *file = fopen(path, "r");
    require(file != NULL, "cannot inspect test compositor");
    char *word = NULL;
    size_t size = 0;
    bool virtual = false, has_socket = false, expect_socket = false;
    ssize_t length;
    while ((length = getdelim(&word, &size, 0, file)) > 0) {
        require(word[length - 1] == 0, "truncated compositor argument");
        if (expect_socket) {
            has_socket = !strcmp(word, socket);
            expect_socket = false;
        } else if (!strcmp(word, "--socket")) {
            expect_socket = true;
        } else if (!strcmp(word, "--virtual")) {
            virtual = true;
        }
    }
    require(feof(file) && !ferror(file) && !expect_socket, "incomplete compositor arguments");
    free(word);
    fclose(file);
    require(virtual && has_socket, "expected virtual compositor with private socket");
    return owner;
}

static struct ei_device *test_pointer(struct ei *ei, bool range, struct ei_device **keyboard) {
    struct ei_device *pointer = NULL;
    struct pollfd descriptor = { .fd = ei_get_fd(ei), .events = POLLIN };
    while (!pointer || (range && !*keyboard)) {
        ei_dispatch(ei);
        struct ei_event *event;
        while ((event = ei_get_event(ei))) {
            enum ei_event_type type = ei_event_get_type(event);
            require(type != EI_EVENT_DISCONNECT, "lost EIS connection");
            if (type == EI_EVENT_SEAT_ADDED) {
                if (range) {
                    ei_seat_bind_capabilities(ei_event_get_seat(event), EI_DEVICE_CAP_POINTER_ABSOLUTE,
                                              EI_DEVICE_CAP_BUTTON, EI_DEVICE_CAP_KEYBOARD, NULL);
                } else {
                    ei_seat_bind_capabilities(ei_event_get_seat(event), EI_DEVICE_CAP_POINTER_ABSOLUTE,
                                              EI_DEVICE_CAP_BUTTON, NULL);
                }
            } else if (type == EI_EVENT_DEVICE_RESUMED) {
                struct ei_device *device = ei_event_get_device(event);
                if (!pointer && ei_device_has_capability(device, EI_DEVICE_CAP_POINTER_ABSOLUTE) &&
                    ei_device_has_capability(device, EI_DEVICE_CAP_BUTTON) &&
                    ei_device_get_region_at(device, 2500, 110)) pointer = ei_device_ref(device);
                if (range && !*keyboard && ei_device_has_capability(device, EI_DEVICE_CAP_KEYBOARD))
                    *keyboard = ei_device_ref(device);
            }
            ei_event_unref(event);
        }
        if (!pointer || (range && !*keyboard))
            require(poll(&descriptor, 1, 1200) > 0, "no virtual input available");
    }
    return pointer;
}

static void shift(struct ei *ei, struct ei_device *keyboard, bool down) {
    ei_device_keyboard_key(keyboard, KEY_LEFTSHIFT, down);
    ei_device_frame(keyboard, ei_now(ei));
    ei_dispatch(ei);
}

static void synchronize(struct ei *ei) {
    // Let KWin process the last frame before disconnecting the pointer.
    struct ei_ping *ping = ei_new_ping(ei);
    require(ping != NULL, "cannot request synchronization");
    ei_ping(ping);
    bool done = false;
    while (!done) {
        struct pollfd descriptor = { .fd = ei_get_fd(ei), .events = POLLIN };
        ei_dispatch(ei);
        struct ei_event *event;
        while ((event = ei_get_event(ei))) {
            enum ei_event_type type = ei_event_get_type(event);
            require(type != EI_EVENT_DISCONNECT, "lost EIS connection");
            if (type == EI_EVENT_PONG) done = true;
            ei_event_unref(event);
        }
        if (!done) require(poll(&descriptor, 1, 1200) > 0, "no frame acknowledgement");
    }
    ei_ping_unref(ping);
}

// The drag fixture accepts the native pickup, two destinations and the
// release in that order. Never extend this to arbitrary input or locations.
static void run_drag(struct ei *ei, struct ei_device *device) {
    puts("ready");
    ei_device_start_emulating(device, 1);
    for (int frame = 0; frame < 10; ++frame) {
        char line[80];
        require(fgets(line, sizeof(line), stdin) != NULL, "missing drag frame");
        if (frame == 1 || frame == 9) {
            require(!strcmp(line, frame == 1 ? "down\n" : "up\n"), "unexpected drag button");
            ei_device_button_button(device, BTN_LEFT, frame == 1);
        } else {
            double x, y;
            char extra;
            require(sscanf(line, "move %lf %lf %c", &x, &y, &extra) == 2 &&
                    (frame < 5 ? x > 1900 && x < 1940 && y > 95 && y < 115 :
                     frame < 7 ? x > 1900 && x < 1940 && y > 184 && y < 210 :
                                 x > 258 && x < 284 && y > 1020 && y < 1050) &&
                    ei_device_get_region_at(device, x, y), "move missed the drag fixture");
            ei_device_pointer_motion_absolute(device, x, y);
        }
        ei_device_frame(device, ei_now(ei));
        synchronize(ei);
        puts("frame");
    }
    ei_device_stop_emulating(device);
    synchronize(ei);
}

// Only the top button or last list row on the right-hand display, then a
// single left click or cancellation. The range case cannot send a plain click.
static void run_check(struct ei *ei, struct ei_device *device, struct ei_device *keyboard) {
    puts("ready");
    double x, y;
    char line[80];
    require(fgets(line, sizeof(line), stdin) && sscanf(line, "move %lf %lf", &x, &y) == 2 &&
            x > 2480 && x < 2520 && (keyboard ? y > 380 && y < 570 : y > 65 && y < 140) &&
            ei_device_get_region_at(device, x, y),
            "move missed the GTK fixture");
    ei_device_start_emulating(device, 1);
    ei_device_pointer_motion_absolute(device, x, y);
    ei_device_frame(device, ei_now(ei));
    ei_dispatch(ei);
    bool ok = fgets(line, sizeof(line), stdin) != NULL;
    if (keyboard) {
        require(ok && !strcmp(line, "shift-down\n"), "missing select modifier");
        if (keyboard != device) ei_device_start_emulating(keyboard, 2);
        shift(ei, keyboard, true);
        ok = fgets(line, sizeof(line), stdin) != NULL;
    }
    if (ok && !strcmp(line, "down\n")) {
        ei_device_button_button(device, BTN_LEFT, true);
        ei_device_frame(device, ei_now(ei));
        ei_dispatch(ei);
        ok = fgets(line, sizeof(line), stdin) && !strcmp(line, "up\n");
        ei_device_button_button(device, BTN_LEFT, false);
        ei_device_frame(device, ei_now(ei));
        if (keyboard && ok) ok = fgets(line, sizeof(line), stdin) != NULL;
    } else if (!keyboard) {
        ok = ok && !strcmp(line, "cancel\n");
    }
    if (keyboard) {
        shift(ei, keyboard, false);
        if (keyboard != device) ei_device_stop_emulating(keyboard);
        ok = ok && !strcmp(line, "shift-up\n");
    }
    ei_device_stop_emulating(device);
    require(ok, "missing release or unexpected order");
    synchronize(ei);
    puts("done");
}

int main(int argc, char **argv) {
    bool range = argc == 2 && !strcmp(argv[1], "--range");
    bool drag = argc == 2 && !strcmp(argv[1], "--drag");
    require(argc == 1 || range || drag, "unexpected argument");
    const char *home = getenv("HOME"), *runtime = getenv("XDG_RUNTIME_DIR"), *system = getenv("DBUS_SYSTEM_BUS_ADDRESS");
    require(home && runtime && system && !strncmp(runtime, home, strlen(home)) &&
            !strcmp(runtime + strlen(home), "/run") && !strncmp(system, "unix:path=", 10) &&
            !strncmp(system + 10, runtime, strlen(runtime)) && !strcmp(system + 10 + strlen(runtime), "/no-system-bus"),
            "expected isolated runtime");
    sd_bus *bus = NULL;
    sd_bus_creds *creds = NULL;
    sd_bus_message *reply = NULL;
    sd_bus_error error = SD_BUS_ERROR_NULL;
    require(sd_bus_open_user(&bus) >= 0, "cannot open private bus");
    const char *owner = test_owner(bus, &creds);
    int rc = sd_bus_call_method(bus, owner, EIS_PATH, EIS_IFACE, "connectToEIS", &error, &reply, "i", range ? 3 : 2);
    require(rc >= 0, error.message ? error.message : "EIS unavailable");
    int fd, cookie;
    require(sd_bus_message_read(reply, "hi", &fd, &cookie) > 0, "no EIS socket");
    struct ei *ei = ei_new_sender(NULL);
    require(ei != NULL, "cannot allocate sender");
    ei_configure_name(ei, "Arpino virtual GTK check");
    int copy = fcntl(fd, F_DUPFD_CLOEXEC, 3);
    require(copy >= 0 && ei_setup_backend_fd(ei, copy) == 0, "cannot attach to test compositor");
    sd_bus_message_unref(reply);
    struct ei_device *keyboard = NULL;
    struct ei_device *device = test_pointer(ei, range, &keyboard);
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (drag) run_drag(ei, device);
    else run_check(ei, device, keyboard);
    if (keyboard) ei_device_unref(keyboard);
    ei_device_unref(device);
    ei_unref(ei);
    sd_bus_call_method(bus, owner, EIS_PATH, EIS_IFACE, "disconnect", NULL, NULL, "i", cookie);
    sd_bus_creds_unref(creds);
    sd_bus_unref(bus);
    return 0;
}
