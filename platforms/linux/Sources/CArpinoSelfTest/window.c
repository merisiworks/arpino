#define _GNU_SOURCE
#include "arpino_self_test.h"

#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>

#include "../CArpinoLinux/protocol/viewporter-client-protocol.h"
#include "../CArpinoLinux/protocol/wlr-layer-shell-unstable-v1-client-protocol.h"

typedef struct {
    struct wl_output *output;
    char name[64];
} Screen;

struct ArpinoTestWindow {
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_compositor *compositor;
    struct wl_shm *shm;
    struct wl_seat *seat;
    struct wl_pointer *pointer;
    struct zwlr_layer_shell_v1 *layers;
    struct wp_viewporter *viewporter;
    struct wl_surface *surface;
    struct zwlr_layer_surface_v1 *layer;
    Screen screens[16];
    int screenCount;
    ArpinoTestWindowState state;
};

static void heard(ArpinoTestWindow *w) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    w->state.lastNs = (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec;
}

static void enter(void *data, struct wl_pointer *p, uint32_t serial, struct wl_surface *s, wl_fixed_t x, wl_fixed_t y) {
    (void)p; (void)serial;
    ArpinoTestWindow *w = data;
    if (s != w->surface) return;
    w->state.inside = 1;
    w->state.enters++;
    w->state.x = wl_fixed_to_double(x);
    w->state.y = wl_fixed_to_double(y);
    heard(w);
}
static void leave(void *data, struct wl_pointer *p, uint32_t serial, struct wl_surface *s) {
    (void)p; (void)serial; (void)s;
    ArpinoTestWindow *w = data;
    w->state.inside = 0;
    w->state.leaves++;
}
static void motion(void *data, struct wl_pointer *p, uint32_t time, wl_fixed_t x, wl_fixed_t y) {
    (void)p; (void)time;
    ArpinoTestWindow *w = data;
    w->state.moves++;
    w->state.x = wl_fixed_to_double(x);
    w->state.y = wl_fixed_to_double(y);
    heard(w);
}
static void button(void *data, struct wl_pointer *p, uint32_t serial, uint32_t time, uint32_t code, uint32_t down) {
    (void)p; (void)serial; (void)time;
    ArpinoTestWindow *w = data;
    if (code < 0x110 || code > 0x112) return;
    if (down) {
        w->state.presses[code - 0x110]++;
        w->state.pressX = w->state.x;
        w->state.pressY = w->state.y;
    } else {
        w->state.releases[code - 0x110]++;
    }
    heard(w);
}
static void axis(void *data, struct wl_pointer *p, uint32_t time, uint32_t axis, wl_fixed_t value) {
    (void)p; (void)time;
    ArpinoTestWindow *w = data;
    if (axis == WL_POINTER_AXIS_VERTICAL_SCROLL) w->state.scrollY += wl_fixed_to_double(value);
    else w->state.scrollX += wl_fixed_to_double(value);
    heard(w);
}
static void frame(void *data, struct wl_pointer *p) { (void)data; (void)p; }
static void axis_source(void *data, struct wl_pointer *p, uint32_t s) { (void)data; (void)p; (void)s; }
static void axis_stop(void *data, struct wl_pointer *p, uint32_t t, uint32_t a) { (void)data; (void)p; (void)t; (void)a; }
static void axis_discrete(void *data, struct wl_pointer *p, uint32_t a, int32_t v) { (void)data; (void)p; (void)a; (void)v; }
static void axis_value120(void *data, struct wl_pointer *p, uint32_t a, int32_t v) {
    (void)p;
    if (a == WL_POINTER_AXIS_VERTICAL_SCROLL) ((ArpinoTestWindow *)data)->state.notches120 += v;
}
static const struct wl_pointer_listener pointer_listener = {
    .enter = enter, .leave = leave, .motion = motion, .button = button, .axis = axis, .frame = frame,
    .axis_source = axis_source, .axis_stop = axis_stop, .axis_discrete = axis_discrete,
    .axis_value120 = axis_value120,
};

static void capabilities(void *data, struct wl_seat *seat, uint32_t what) {
    ArpinoTestWindow *w = data;
    if (!(what & WL_SEAT_CAPABILITY_POINTER) || w->pointer) return;
    w->pointer = wl_seat_get_pointer(seat);
    wl_pointer_add_listener(w->pointer, &pointer_listener, w);
}
static void seat_name(void *data, struct wl_seat *seat, const char *name) { (void)data; (void)seat; (void)name; }
static const struct wl_seat_listener seat_listener = {.capabilities = capabilities, .name = seat_name};

static void o_geometry(void *d, struct wl_output *o, int32_t x, int32_t y, int32_t w, int32_t h, int32_t s,
                       const char *a, const char *b, int32_t t) {
    (void)d; (void)o; (void)x; (void)y; (void)w; (void)h; (void)s; (void)a; (void)b; (void)t;
}
static void o_mode(void *d, struct wl_output *o, uint32_t f, int32_t w, int32_t h, int32_t r) {
    (void)d; (void)o; (void)f; (void)w; (void)h; (void)r;
}
static void o_done(void *d, struct wl_output *o) { (void)d; (void)o; }
static void o_scale(void *d, struct wl_output *o, int32_t f) { (void)d; (void)o; (void)f; }
static void o_name(void *d, struct wl_output *o, const char *name) {
    (void)o;
    strncpy(((Screen *)d)->name, name, sizeof ((Screen *)d)->name - 1);
}
static void o_text(void *d, struct wl_output *o, const char *t) { (void)d; (void)o; (void)t; }
static const struct wl_output_listener output_listener = {
    .geometry = o_geometry, .mode = o_mode, .done = o_done, .scale = o_scale, .name = o_name, .description = o_text,
};

static void added(void *data, struct wl_registry *r, uint32_t id, const char *name, uint32_t version) {
    ArpinoTestWindow *w = data;
    if (!strcmp(name, wl_compositor_interface.name)) w->compositor = wl_registry_bind(r, id, &wl_compositor_interface, 4);
    else if (!strcmp(name, wl_shm_interface.name)) w->shm = wl_registry_bind(r, id, &wl_shm_interface, 1);
    else if (!strcmp(name, wp_viewporter_interface.name)) w->viewporter = wl_registry_bind(r, id, &wp_viewporter_interface, 1);
    else if (!strcmp(name, zwlr_layer_shell_v1_interface.name)) w->layers = wl_registry_bind(r, id, &zwlr_layer_shell_v1_interface, 4);
    else if (!strcmp(name, wl_seat_interface.name) && version >= 8 && !w->seat) {
        w->seat = wl_registry_bind(r, id, &wl_seat_interface, 8);
        wl_seat_add_listener(w->seat, &seat_listener, w);
    } else if (!strcmp(name, wl_output_interface.name) && version >= 4 && w->screenCount < 16) {
        Screen *s = &w->screens[w->screenCount++];
        s->output = wl_registry_bind(r, id, &wl_output_interface, 4);
        wl_output_add_listener(s->output, &output_listener, s);
    }
}
static void removed(void *data, struct wl_registry *r, uint32_t id) { (void)data; (void)r; (void)id; }
static const struct wl_registry_listener registry_listener = {.global = added, .global_remove = removed};

static void configure(void *data, struct zwlr_layer_surface_v1 *layer, uint32_t serial, uint32_t width, uint32_t height) {
    ArpinoTestWindow *w = data;
    zwlr_layer_surface_v1_ack_configure(layer, serial);
    w->state.width = (int)width;
    w->state.height = (int)height;
}
static void closed(void *data, struct zwlr_layer_surface_v1 *layer) {
    (void)layer;
    ((ArpinoTestWindow *)data)->state.closed = 1;
}
static const struct zwlr_layer_surface_v1_listener layer_listener = {.configure = configure, .closed = closed};

ArpinoTestWindow *arpino_test_window_open(const char *output) {
    ArpinoTestWindow *w = calloc(1, sizeof *w);
    if (!w) return NULL;
    struct wl_output *target = NULL;
    w->display = wl_display_connect(NULL);
    if (!w->display) goto failed;
    w->registry = wl_display_get_registry(w->display);
    wl_registry_add_listener(w->registry, &registry_listener, w);
    if (wl_display_roundtrip(w->display) < 0 || wl_display_roundtrip(w->display) < 0) goto failed;
    for (int i = 0; i < w->screenCount; i++)
        if (!strcmp(w->screens[i].name, output)) target = w->screens[i].output;
    if (!target || !w->compositor || !w->shm || !w->viewporter || !w->layers || !w->pointer) goto failed;

    w->surface = wl_compositor_create_surface(w->compositor);
    w->layer = zwlr_layer_shell_v1_get_layer_surface(
        w->layers, w->surface, target, ZWLR_LAYER_SHELL_V1_LAYER_TOP, "utility");
    zwlr_layer_surface_v1_add_listener(w->layer, &layer_listener, w);
    zwlr_layer_surface_v1_set_anchor(w->layer,
        ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP | ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM
            | ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT | ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT);
    zwlr_layer_surface_v1_set_exclusive_zone(w->layer, -1);
    wl_surface_commit(w->surface);
    if (wl_display_roundtrip(w->display) < 0 || !w->state.width || !w->state.height) goto failed;

    /* One opaque grey pixel, stretched. */
    int fd = memfd_create("arpino-test", MFD_CLOEXEC);
    uint32_t grey = 0xff3a4250;
    if (fd < 0 || write(fd, &grey, 4) != 4) goto failed;
    struct wl_shm_pool *pool = wl_shm_create_pool(w->shm, fd, 4);
    struct wl_buffer *buffer = wl_shm_pool_create_buffer(pool, 0, 1, 1, 4, WL_SHM_FORMAT_XRGB8888);
    wl_shm_pool_destroy(pool);
    close(fd);
    wp_viewport_set_destination(wp_viewporter_get_viewport(w->viewporter, w->surface), w->state.width, w->state.height);
    wl_surface_attach(w->surface, buffer, 0, 0);
    wl_surface_damage_buffer(w->surface, 0, 0, 1, 1);
    wl_surface_commit(w->surface);
    if (wl_display_roundtrip(w->display) < 0) goto failed;
    return w;
failed:
    arpino_test_window_close(w);
    return NULL;
}

int arpino_test_window_pump(ArpinoTestWindow *w, int milliseconds) {
    while (wl_display_prepare_read(w->display) != 0)
        if (wl_display_dispatch_pending(w->display) < 0) return -1;
    wl_display_flush(w->display);
    struct pollfd p = {.fd = wl_display_get_fd(w->display), .events = POLLIN};
    if (poll(&p, 1, milliseconds) <= 0) {
        wl_display_cancel_read(w->display);
        return 0;
    }
    if (wl_display_read_events(w->display) < 0) return -1;
    return wl_display_dispatch_pending(w->display) < 0 ? -1 : 1;
}

static void answered(void *data, struct wl_callback *callback, uint32_t serial) {
    (void)callback; (void)serial;
    *(int *)data = 1;
}
static const struct wl_callback_listener answer_listener = {.done = answered};

int arpino_test_window_sync(ArpinoTestWindow *w) {
    int done = 0, failed = 0;
    struct wl_callback *callback = wl_display_sync(w->display);
    if (!callback) return -1;
    wl_callback_add_listener(callback, &answer_listener, &done);
    for (int i = 0; i < 50 && !done && !failed; i++) failed = arpino_test_window_pump(w, 10) < 0;
    wl_callback_destroy(callback);
    return done && !failed ? 0 : -1;
}

const ArpinoTestWindowState *arpino_test_window_state(ArpinoTestWindow *w) { return &w->state; }

/* The compositor frees everything of a connection that ends. */
void arpino_test_window_close(ArpinoTestWindow *w) {
    if (w->display) wl_display_disconnect(w->display);
    free(w);
}
