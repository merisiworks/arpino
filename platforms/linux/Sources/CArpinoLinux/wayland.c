#define _GNU_SOURCE
#include "arpino_linux.h"
#include "GridOpening.h"
#include "Expansion.h"
#include "Selection.h"
#include "protocol/ext-background-effect-v1-client-protocol.h"

#include <cairo.h>
#include <errno.h>
#include <linux/input-event-codes.h>
#include <math.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include <xkbcommon/xkbcommon.h>

#include "protocol/fractional-scale-v1-client-protocol.h"
#include "protocol/viewporter-client-protocol.h"
#include "protocol/wlr-layer-shell-unstable-v1-client-protocol.h"
#include "protocol/xdg-output-unstable-v1-client-protocol.h"

/* A compositor that takes longer than this to answer counts as stuck. */
#define ANSWER_MS 1000
/* The compositor may keep the last unmapped surface until a replacement
   commits. An opening reserves its finished grid and alternates two frames.
   Slots acquire memory on demand, including the fourth on a quick reopen. */
#define BUFFER_COUNT 4

typedef struct Output {
    struct wl_list link;
    ArpinoDisplay *display;
    uint32_t global;
    struct wl_output *output;
    struct zxdg_output_v1 *xdg;
    ArpinoOutput info;
} Output;

typedef struct {
    struct wl_buffer *buffer;
    void *pixels;
    size_t size;
    int width, height;
    int busy, containsSample;
} Buffer;

typedef struct Overlay {
    struct wl_list link;
    ArpinoDisplay *display;
    char output[64];
    struct wl_surface *surface;
    struct zwlr_layer_surface_v1 *layer;
    struct wp_viewport *viewport;
    struct wp_fractional_scale_v1 *fractional;
    struct ext_background_effect_surface_v1 *effect;
    int configured, closed;
    uint32_t width, height;
    // Only the UI thread owns these. The finished buffer stays reserved
    // until the animation finishes or another presentation supersedes it.
    Buffer *finished;
    struct wl_callback *frame;
    ArpinoGridOpening opening;
    ArpinoSelection *selection;
    ArpinoExpansion *expansion;
    int selected;
    double selectedX, selectedY, selectedWidth, selectedHeight;
    uint64_t started, nextFrame, finishAt;
} Overlay;

struct ArpinoDisplay {
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_compositor *compositor;
    struct wl_shm *shm;
    struct wl_seat *seat;
    uint32_t seatGlobal;
    struct wl_keyboard *keyboard;
    struct xkb_keymap *keymap;
    int keymapChanged;
    struct zwlr_layer_shell_v1 *layers;
    struct ext_background_effect_manager_v1 *effects;
    uint32_t effectsGlobal, effectsCapabilities;
    struct wp_viewporter *viewporter;
    struct wp_fractional_scale_manager_v1 *scales;
    struct zxdg_output_manager_v1 *xdgOutputs;
    struct wl_list outputs, overlays;
    int changed;
    int incomplete; /* an output could not be followed */
    int hideUnconfirmed; /* the compositor has not answered since a removal */
    /* Kept between sessions, so opening the grid does not wait for memory. */
    Buffer buffers[BUFFER_COUNT];
    ArpinoOverlayFacts facts;
};

/* ---- Waiting with a limit --------------------------------------------- */

static int read_events(ArpinoDisplay *d, int timeout) {
    while (wl_display_prepare_read(d->display) != 0)
        if (wl_display_dispatch_pending(d->display) < 0) return -EPIPE;
    if (wl_display_flush(d->display) < 0 && errno != EAGAIN) {
        wl_display_cancel_read(d->display);
        return -EPIPE;
    }
    struct pollfd p = {.fd = wl_display_get_fd(d->display), .events = POLLIN};
    if (poll(&p, 1, timeout) <= 0) {
        wl_display_cancel_read(d->display);
        return 0;
    }
    if (wl_display_read_events(d->display) < 0) return -EPIPE;
    return wl_display_dispatch_pending(d->display) < 0 ? -EPIPE : 1;
}

static void answered(void *data, struct wl_callback *callback, uint32_t serial) {
    (void)callback;
    (void)serial;
    *(int *)data = 1;
}
static const struct wl_callback_listener answer_listener = {.done = answered};

/* Returns once the compositor has handled everything sent so far, or
   -ETIMEDOUT. Unlike wl_display_roundtrip it cannot wait for ever. */
static int settle_until(ArpinoDisplay *d, uint64_t deadline) {
    int done = 0, failed = 0;
    struct wl_callback *callback = wl_display_sync(d->display);
    if (!callback) return -EPIPE;
    wl_callback_add_listener(callback, &answer_listener, &done);
    while (!done && !failed) {
        uint64_t now = arpino_now();
        if (now >= deadline) { failed = -ETIMEDOUT; break; }
        int result = read_events(d, (int)((deadline - now) / 1000000) + 1);
        if (result < 0) failed = result;
    }
    wl_callback_destroy(callback);
    return done ? 0 : failed;
}

static int settle(ArpinoDisplay *d) {
    return settle_until(d, arpino_now() + ANSWER_MS * 1000000ull);
}

/* ---- Outputs ----------------------------------------------------------- */

static void out_geometry(void *data, struct wl_output *o, int32_t x, int32_t y, int32_t w, int32_t h,
                         int32_t subpixel, const char *make, const char *model, int32_t transform) {
    (void)o; (void)x; (void)y; (void)w; (void)h; (void)subpixel; (void)make; (void)model;
    ((Output *)data)->info.transform = transform;
}
static void out_mode(void *data, struct wl_output *o, uint32_t flags, int32_t w, int32_t h, int32_t hz) {
    (void)o; (void)hz;
    if (!(flags & WL_OUTPUT_MODE_CURRENT)) return;
    ((Output *)data)->info.modeWidth = w;
    ((Output *)data)->info.modeHeight = h;
}
static void out_done(void *data, struct wl_output *o) { (void)o; ((Output *)data)->display->changed = 1; }
static void out_scale(void *data, struct wl_output *o, int32_t factor) { (void)data; (void)o; (void)factor; }
static void out_name(void *data, struct wl_output *o, const char *name) {
    (void)o;
    snprintf(((Output *)data)->info.name, sizeof ((Output *)data)->info.name, "%s", name);
}
static void out_description(void *data, struct wl_output *o, const char *text) { (void)data; (void)o; (void)text; }
static const struct wl_output_listener output_listener = {
    .geometry = out_geometry, .mode = out_mode, .done = out_done, .scale = out_scale,
    .name = out_name, .description = out_description,
};

static void xdg_position(void *data, struct zxdg_output_v1 *x, int32_t px, int32_t py) {
    (void)x;
    ((Output *)data)->info.logicalX = px;
    ((Output *)data)->info.logicalY = py;
}
static void xdg_size(void *data, struct zxdg_output_v1 *x, int32_t w, int32_t h) {
    (void)x;
    ((Output *)data)->info.logicalWidth = w;
    ((Output *)data)->info.logicalHeight = h;
}
static void xdg_done(void *data, struct zxdg_output_v1 *x) { (void)data; (void)x; }
static void xdg_text(void *data, struct zxdg_output_v1 *x, const char *text) { (void)data; (void)x; (void)text; }
static const struct zxdg_output_v1_listener xdg_listener = {
    .logical_position = xdg_position, .logical_size = xdg_size, .done = xdg_done,
    .name = xdg_text, .description = xdg_text,
};

static void destroy_output(Output *o) {
    wl_list_remove(&o->link);
    if (o->xdg) zxdg_output_v1_destroy(o->xdg);
    if (!o->output) {}
    else if (wl_output_get_version(o->output) >= WL_OUTPUT_RELEASE_SINCE_VERSION) wl_output_release(o->output);
    else wl_output_destroy(o->output);
    free(o);
}

/* An output that cannot be followed makes the whole layout unknown: a click
   placed by a layout with a piece missing would land elsewhere. */
static void describe_further(ArpinoDisplay *d, Output *o) {
    o->xdg = zxdg_output_manager_v1_get_xdg_output(d->xdgOutputs, o->output);
    if (o->xdg) zxdg_output_v1_add_listener(o->xdg, &xdg_listener, o);
    else d->incomplete = 1;
}

/* ---- Globals ----------------------------------------------------------- */

static uint32_t least(uint32_t a, uint32_t b) { return a < b ? a : b; }

/* ---- Legends on physical keys ----------------------------------------- */

static void replace_keymap(ArpinoDisplay *d, struct xkb_keymap *map) {
    xkb_keymap_unref(d->keymap);
    d->keymap = map;
    d->keymapChanged = 1;
}

static void keyboard_map(void *data, struct wl_keyboard *keyboard, uint32_t format, int fd, uint32_t size) {
    (void)keyboard;
    struct xkb_keymap *map = NULL;
    if (format == WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 && size > 1 && size <= (8u << 20)) {
        char *text = malloc(size);
        if (text && pread(fd, text, size, 0) == (ssize_t)size && !text[size - 1]) {
            struct xkb_context *context = xkb_context_new(
                XKB_CONTEXT_NO_DEFAULT_INCLUDES | XKB_CONTEXT_NO_ENVIRONMENT_NAMES);
            if (context) {
                map = xkb_keymap_new_from_string(context, text, XKB_KEYMAP_FORMAT_TEXT_V1,
                                                 XKB_KEYMAP_COMPILE_NO_FLAGS);
                xkb_context_unref(context);
            }
        }
        free(text);
    }
    close(fd);
    replace_keymap(data, map);
}

/* Surfaces never take focus. Only the map is used, never a typed key. */
static void keyboard_enter(void *d, struct wl_keyboard *k, uint32_t n, struct wl_surface *s, struct wl_array *a) {
    (void)d; (void)k; (void)n; (void)s; (void)a;
}
static void keyboard_leave(void *d, struct wl_keyboard *k, uint32_t n, struct wl_surface *s) {
    (void)d; (void)k; (void)n; (void)s;
}
static void keyboard_key(void *d, struct wl_keyboard *k, uint32_t n, uint32_t t, uint32_t key, uint32_t state) {
    (void)d; (void)k; (void)n; (void)t; (void)key; (void)state;
}
static void keyboard_modifiers(void *d, struct wl_keyboard *k, uint32_t n, uint32_t a, uint32_t b,
                               uint32_t c, uint32_t group) {
    (void)d; (void)k; (void)n; (void)a; (void)b; (void)c; (void)group;
}
static void keyboard_repeat(void *d, struct wl_keyboard *k, int32_t rate, int32_t delay) {
    (void)d; (void)k; (void)rate; (void)delay;
}
static const struct wl_keyboard_listener keyboard_listener = {
    .keymap = keyboard_map, .enter = keyboard_enter, .leave = keyboard_leave, .key = keyboard_key,
    .modifiers = keyboard_modifiers, .repeat_info = keyboard_repeat
};

static void seat_capabilities(void *data, struct wl_seat *seat, uint32_t capabilities) {
    ArpinoDisplay *d = data;
    if (capabilities & WL_SEAT_CAPABILITY_KEYBOARD) {
        if (d->keyboard) return;
        d->keyboard = wl_seat_get_keyboard(seat);
        if (d->keyboard) wl_keyboard_add_listener(d->keyboard, &keyboard_listener, d);
    } else if (d->keyboard) {
        wl_keyboard_release(d->keyboard);
        d->keyboard = NULL;
        replace_keymap(d, NULL);
    }
}

static void seat_name(void *data, struct wl_seat *seat, const char *name) { (void)data; (void)seat; (void)name; }
static const struct wl_seat_listener seat_listener = {.capabilities = seat_capabilities, .name = seat_name};

static void forget_seat(ArpinoDisplay *d) {
    if (!d->seat) return;
    seat_capabilities(d, d->seat, 0);
    wl_seat_release(d->seat);
    d->seat = NULL;
}

int arpino_display_take_keymap_change(ArpinoDisplay *d) {
    int changed = d->keymapChanged;
    d->keymapChanged = 0;
    return changed;
}

uint32_t arpino_display_keymap_groups(ArpinoDisplay *d) {
    return d->keymap ? xkb_keymap_num_layouts(d->keymap) : 0;
}

/* As with UCKeyTranslate in MacKeyboardLegend, show an accent on its
   own key. A dead keysym has no text until composed. Leaving the US
   punctuation there can duplicate another label and lose the whole map. */
static uint32_t printed_symbol(xkb_keysym_t symbol) {
    switch (symbol) {
    case XKB_KEY_dead_grave:       return '`';
    case XKB_KEY_dead_acute:       return 0x00b4;
    case XKB_KEY_dead_circumflex:  return '^';
    case XKB_KEY_dead_tilde:       return '~';
    case XKB_KEY_dead_macron:      return 0x00af;
    case XKB_KEY_dead_breve:       return 0x02d8;
    case XKB_KEY_dead_abovedot:    return 0x02d9;
    case XKB_KEY_dead_diaeresis:   return 0x00a8;
    case XKB_KEY_dead_abovering:   return 0x02da;
    case XKB_KEY_dead_doubleacute: return 0x02dd;
    case XKB_KEY_dead_caron:       return 0x02c7;
    case XKB_KEY_dead_cedilla:     return 0x00b8;
    case XKB_KEY_dead_ogonek:      return 0x02db;
    default: return xkb_keysym_to_utf32(symbol);
    }
}

uint32_t arpino_display_key_symbol(ArpinoDisplay *d, uint32_t group, uint16_t code, int shifted) {
    if (!d->keymap || group >= xkb_keymap_num_layouts(d->keymap)) return 0;
    const xkb_keysym_t *symbols;
    /* Wayland keymaps number evdev positions starting at 8. Read the
       unmodified and shifted levels, independently of any held modifiers. */
    int count = xkb_keymap_key_get_syms_by_level(d->keymap, code + 8, group, shifted ? 1 : 0, &symbols);
    return count == 1 ? printed_symbol(symbols[0]) : 0;
}

/* ---- Shift for Quick Mode range selection ----------------------------- */

/* The public wire interface in KDE plasma-wayland-protocols, keystate.xml.
   Version 5 distinguishes a depressed Shift from a latch or lock. */
static const struct wl_message keystate_requests[] = {{"fetchStates", "", NULL}, {"destroy", "4", NULL}};
static const struct wl_message keystate_events[] = {{"stateChanged", "uu", NULL}};
static const struct wl_interface keystate_interface = {
    "org_kde_kwin_keystate", 5, 2, keystate_requests, 1, keystate_events
};
enum { KS_ALT = 3, KS_SHIFT = 5, KS_ALTGR = 7, KS_PRESSED = 3 };
struct ArpinoShiftProbe {
    ArpinoDisplay input;
    struct wl_proxy *state;
    uint32_t stateGlobal, seen, shift;
    int invalid;
};

static int keystate_event(const void *implementation, void *object, uint32_t opcode,
                          const struct wl_message *message, union wl_argument *args) {
    (void)implementation; (void)message;
    ArpinoShiftProbe *probe = wl_proxy_get_user_data(object);
    if (opcode != 0) { probe->invalid = 1; return 0; }
    uint32_t key = args[0].u, state = args[1].u;
    if (key < KS_ALT) return 0; /* Caps, Num and Scroll lock LEDs */
    if (key > KS_ALTGR || (state && (key != KS_SHIFT || state != KS_PRESSED))) {
        probe->invalid = 1;
        return 0;
    }
    if (key == KS_SHIFT) probe->shift = state;
    probe->seen |= 1u << (key - KS_ALT);
    return 0;
}

static void shift_global(void *data, struct wl_registry *registry, uint32_t id,
                         const char *name, uint32_t version) {
    ArpinoShiftProbe *probe = data;
    ArpinoDisplay *d = &probe->input;
    if (!strcmp(name, keystate_interface.name)) {
        if (probe->state || version < 5) { probe->invalid = 1; return; }
        probe->stateGlobal = id;
        probe->state = wl_registry_bind(registry, id, &keystate_interface, 5);
        if (!probe->state || wl_proxy_add_dispatcher(probe->state, keystate_event, NULL, probe) < 0)
            probe->invalid = 1;
    } else if (!strcmp(name, wl_seat_interface.name)) {
        if (d->seat || version < 5) { probe->invalid = 1; return; }
        d->seatGlobal = id;
        d->seat = wl_registry_bind(registry, id, &wl_seat_interface, 5);
        if (!d->seat || wl_seat_add_listener(d->seat, &seat_listener, d) < 0) probe->invalid = 1;
    }
}

static void shift_removed(void *data, struct wl_registry *registry, uint32_t id) {
    (void)registry;
    ArpinoShiftProbe *probe = data;
    if (id == probe->stateGlobal || id == probe->input.seatGlobal) probe->invalid = 1;
}
static const struct wl_registry_listener shift_listener = {
    .global = shift_global, .global_remove = shift_removed
};

/* Refuse remaps and layout-switching actions before sending any key. Check
   every group because a client without focus cannot infer the active one. */
static int plain_left_shift(struct xkb_keymap *map) {
    const xkb_keycode_t key = KEY_LEFTSHIFT + 8;
    xkb_mod_index_t index = xkb_keymap_mod_get_index(map, XKB_MOD_NAME_SHIFT);
    if (index >= 32 || !xkb_keymap_num_layouts_for_key(map, key)) return 0;
    for (xkb_layout_index_t group = 0; group < xkb_keymap_num_layouts(map); group++) {
        xkb_level_index_t levels = xkb_keymap_num_levels_for_key(map, key, group);
        if (!levels) return 0;
        for (xkb_level_index_t level = 0; level < levels; level++) {
            const xkb_keysym_t *syms;
            if (xkb_keymap_key_get_syms_by_level(map, key, group, level, &syms) != 1 ||
                syms[0] != XKB_KEY_Shift_L) return 0;
        }
        struct xkb_state *state = xkb_state_new(map);
        if (!state) return 0;
        xkb_state_update_mask(state, 0, 0, 0, 0, 0, group);
        xkb_state_update_key(state, key, XKB_KEY_DOWN);
        int valid = xkb_state_serialize_mods(state, XKB_STATE_MODS_DEPRESSED) == (1u << index) &&
            !xkb_state_serialize_mods(state, XKB_STATE_MODS_LATCHED | XKB_STATE_MODS_LOCKED) &&
            xkb_state_serialize_layout(state, XKB_STATE_LAYOUT_EFFECTIVE) == group;
        xkb_state_update_key(state, key, XKB_KEY_UP);
        valid = valid && !xkb_state_serialize_mods(state, XKB_STATE_MODS_EFFECTIVE) &&
            xkb_state_serialize_layout(state, XKB_STATE_LAYOUT_EFFECTIVE) == group;
        xkb_state_unref(state);
        if (!valid) return 0;
    }
    return 1;
}

void arpino_shift_close(ArpinoShiftProbe *probe) {
    if (!probe) return;
    ArpinoDisplay *d = &probe->input;
    forget_seat(d);
    if (probe->state) wl_proxy_destroy(probe->state);
    if (d->registry) wl_registry_destroy(d->registry);
    if (d->display) wl_display_disconnect(d->display);
    free(probe);
}

ArpinoShiftProbe *arpino_shift_open(void) {
    ArpinoShiftProbe *probe = calloc(1, sizeof *probe);
    if (!probe) return NULL;
    ArpinoDisplay *d = &probe->input;
    uint64_t deadline = arpino_now() + 50000000ull;
    d->display = wl_display_connect(NULL);
    if (d->display) d->registry = wl_display_get_registry(d->display);
    if (d->registry && !wl_registry_add_listener(d->registry, &shift_listener, probe) &&
        !settle_until(d, deadline) && probe->state && d->seat && /* registry */
        !settle_until(d, deadline) && d->keyboard &&             /* seat */
        !settle_until(d, deadline) && d->keymap &&              /* keyboard */
        !probe->invalid && plain_left_shift(d->keymap) && arpino_now() < deadline) {
        d->keymapChanged = 0;
        return probe;
    }
    arpino_shift_close(probe);
    return NULL;
}

int arpino_shift_check(ArpinoShiftProbe *probe, int pressed, int wait) {
    if (!probe || probe->invalid) return 0;
    ArpinoDisplay *d = &probe->input;
    uint64_t deadline = arpino_now() + (wait ? 30000000ull : 15000000ull);
    do {
        probe->seen = 0;
        wl_proxy_marshal_flags(probe->state, 0, NULL, 5, 0); /* fetchStates */
        if (settle_until(d, deadline) || probe->invalid || d->keymapChanged ||
            probe->seen != (1u << (KS_ALTGR - KS_ALT + 1)) - 1 || arpino_now() >= deadline) return 0;
        if (probe->shift == (pressed ? KS_PRESSED : 0)) return 1;
        if (!pressed || !wait || read_events(d, 1) < 0) return 0;
    } while (arpino_now() < deadline);
    return 0;
}

/* ---- Display globals -------------------------------------------------- */

static void effect_capabilities(void *data, struct ext_background_effect_manager_v1 *manager, uint32_t flags) {
    ArpinoDisplay *d = data;
    if (manager == d->effects) d->effectsCapabilities = flags;
}
static const struct ext_background_effect_manager_v1_listener effects_listener = {
    .capabilities = effect_capabilities
};

static void global_added(void *data, struct wl_registry *r, uint32_t id, const char *name, uint32_t version) {
    ArpinoDisplay *d = data;
    if (!strcmp(name, wl_compositor_interface.name) && version >= 4) {
        d->compositor = wl_registry_bind(r, id, &wl_compositor_interface, 4);
    } else if (!strcmp(name, wl_shm_interface.name)) {
        d->shm = wl_registry_bind(r, id, &wl_shm_interface, 1);
    } else if (!strcmp(name, wl_seat_interface.name) && version >= 5 && !d->seat) {
        d->seatGlobal = id;
        d->seat = wl_registry_bind(r, id, &wl_seat_interface, 5);
        if (d->seat) wl_seat_add_listener(d->seat, &seat_listener, d);
    } else if (!strcmp(name, zwlr_layer_shell_v1_interface.name)) {
        d->layers = wl_registry_bind(r, id, &zwlr_layer_shell_v1_interface, least(version, 4));
    } else if (!strcmp(name, ext_background_effect_manager_v1_interface.name) && !d->effects) {
        d->effects = wl_registry_bind(r, id, &ext_background_effect_manager_v1_interface, 1);
        if (d->effects) {
            d->effectsGlobal = id;
            ext_background_effect_manager_v1_add_listener(d->effects, &effects_listener, d);
        }
    } else if (!strcmp(name, wp_viewporter_interface.name)) {
        d->viewporter = wl_registry_bind(r, id, &wp_viewporter_interface, 1);
    } else if (!strcmp(name, wp_fractional_scale_manager_v1_interface.name)) {
        d->scales = wl_registry_bind(r, id, &wp_fractional_scale_manager_v1_interface, 1);
    } else if (!strcmp(name, zxdg_output_manager_v1_interface.name)) {
        d->xdgOutputs = wl_registry_bind(r, id, &zxdg_output_manager_v1_interface, least(version, 3));
    } else if (!strcmp(name, wl_output_interface.name) && version >= 4) {
        Output *o = calloc(1, sizeof *o);
        if (!o) { d->incomplete = 1; return; }
        o->display = d;
        o->global = id;
        o->output = wl_registry_bind(r, id, &wl_output_interface, 4);
        if (!o->output) { d->incomplete = 1; free(o); return; }
        wl_output_add_listener(o->output, &output_listener, o);
        wl_list_insert(d->outputs.prev, &o->link);
        if (d->xdgOutputs) describe_further(d, o);
    }
}

static void global_removed(void *data, struct wl_registry *r, uint32_t id) {
    (void)r;
    ArpinoDisplay *d = data;
    if (id == d->seatGlobal) forget_seat(d);
    if (id == d->effectsGlobal && d->effects) {
        ext_background_effect_manager_v1_destroy(d->effects);
        d->effects = NULL;
        d->effectsCapabilities = 0;
    }
    Output *o, *next;
    wl_list_for_each_safe(o, next, &d->outputs, link) {
        if (o->global != id) continue;
        destroy_output(o);
        d->changed = 1;
    }
}
static const struct wl_registry_listener registry_listener = {.global = global_added, .global_remove = global_removed};

ArpinoDisplay *arpino_display_open(char *reason, size_t size) {
    ArpinoDisplay *d = calloc(1, sizeof *d);
    if (!d) { snprintf(reason, size, "out of memory"); return NULL; }
    wl_list_init(&d->outputs);
    wl_list_init(&d->overlays);
    const char *missing = NULL;
    d->display = wl_display_connect(NULL);
    if (!d->display) {
        snprintf(reason, size, "no Wayland session found");
        free(d);
        return NULL;
    }
    d->registry = wl_display_get_registry(d->display);
    if (d->registry) wl_registry_add_listener(d->registry, &registry_listener, d);
    if (!d->registry) missing = "out of memory";
    else if (settle(d) < 0) missing = "the compositor does not answer";
    else if (!d->compositor || !d->shm) missing = "the compositor lacks basic surfaces";
    else if (!d->layers) missing = "the compositor lacks layer-shell";
    else if (!d->viewporter) missing = "the compositor lacks viewporter";
    else if (!d->xdgOutputs) missing = "the compositor lacks xdg-output";
    if (!missing) {
        Output *o;
        wl_list_for_each(o, &d->outputs, link) {
            if (o->xdg) continue;
            describe_further(d, o);
        }
        if (settle(d) < 0 || (d->keyboard && !d->keymap && settle(d) < 0))
            missing = "the compositor does not answer";
        else if (d->incomplete) missing = "out of memory";
    }
    if (missing) {
        snprintf(reason, size, "%s", missing);
        arpino_display_close(d);
        return NULL;
    }
    d->changed = 0;
    return d;
}

int arpino_display_fd(ArpinoDisplay *d) { return wl_display_get_fd(d->display); }

static int advance_animations(ArpinoDisplay *d);

int arpino_display_dispatch(ArpinoDisplay *d) {
    int result;
    while ((result = read_events(d, 0)) > 0) {}
    return result < 0 ? result : advance_animations(d);
}

int arpino_display_outputs(ArpinoDisplay *d, ArpinoOutput *outputs, int max) {
    int count = 0;
    Output *o;
    if (d->incomplete) return -ENOMEM;
    wl_list_for_each(o, &d->outputs, link) {
        if (count == max) return -E2BIG;
        outputs[count++] = o->info;
    }
    return count;
}

int arpino_display_take_change(ArpinoDisplay *d) {
    int changed = d->changed;
    d->changed = 0;
    return changed;
}

/* ---- Overlay ----------------------------------------------------------- */

static void buffer_released(void *data, struct wl_buffer *buffer) {
    (void)buffer;
    Buffer *b = data;
    if (b->containsSample) {
        explicit_bzero(b->pixels, b->size);
        b->containsSample = 0;
    }
    b->busy = 0;
}
static const struct wl_buffer_listener buffer_listener = {.release = buffer_released};

static void free_buffer(Buffer *b) {
    if (b->buffer) wl_buffer_destroy(b->buffer);
    if (b->pixels) munmap(b->pixels, b->size);
    memset(b, 0, sizeof *b);
}

int arpino_buffer_size(uint32_t surfaceWidth, uint32_t surfaceHeight, double scale,
                       int32_t *width, int32_t *height, int32_t *stride, int32_t *bytes) {
    /* The rule of fractional-scale-v1: surface size times scale, rounded.
       Then one buffer pixel is exactly one screen pixel. */
    if (!isfinite(scale) || scale <= 0) return -EINVAL;
    double w = floor(surfaceWidth * scale + 0.5), h = floor(surfaceHeight * scale + 0.5);
    /* Written so that anything that is not a number fails too. */
    if (!(w >= 1 && w <= ARPINO_MAX_SIDE && h >= 1 && h <= ARPINO_MAX_SIDE)) return -EINVAL;
    *width = (int32_t)w;
    *height = (int32_t)h;
    if (__builtin_mul_overflow(*width, 4, stride) || __builtin_mul_overflow(*stride, *height, bytes))
        return -EOVERFLOW;
    return 0;
}

static Buffer *take_buffer(ArpinoDisplay *d, int width, int height, int stride, int bytes) {
    Buffer *unused = NULL;
    for (int i = 0; i < BUFFER_COUNT; i++) {
        Buffer *b = &d->buffers[i];
        if (b->busy) continue;
        if (b->buffer && b->width == width && b->height == height) return b;
        if (!unused || !b->buffer) unused = b;
    }
    if (!unused) return NULL;
    free_buffer(unused);
    size_t size = (size_t)bytes;
    int fd = memfd_create("arpino-overlay", MFD_CLOEXEC);
    if (fd < 0) return NULL;
    void *pixels = MAP_FAILED;
    if (ftruncate(fd, (off_t)size) == 0)
        pixels = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (pixels == MAP_FAILED) {
        close(fd);
        return NULL;
    }
    struct wl_shm_pool *pool = wl_shm_create_pool(d->shm, fd, bytes);
    *unused = (Buffer){.pixels = pixels, .size = size, .width = width, .height = height};
    if (pool) {
        unused->buffer = wl_shm_pool_create_buffer(pool, 0, width, height, stride, WL_SHM_FORMAT_ARGB8888);
        wl_shm_pool_destroy(pool);
    }
    close(fd);
    if (!unused->buffer) {
        free_buffer(unused);
        return NULL;
    }
    wl_buffer_add_listener(unused->buffer, &buffer_listener, unused);
    return unused;
}

static void layer_configure(void *data, struct zwlr_layer_surface_v1 *layer, uint32_t serial,
                            uint32_t width, uint32_t height) {
    Overlay *o = data;
    zwlr_layer_surface_v1_ack_configure(layer, serial);
    o->configured = 1;
    o->width = width;
    o->height = height;
}
static void layer_closed(void *data, struct zwlr_layer_surface_v1 *layer) {
    (void)layer;
    ((Overlay *)data)->closed = 1;
}
static const struct zwlr_layer_surface_v1_listener layer_listener = {.configure = layer_configure, .closed = layer_closed};

static void preferred_scale(void *data, struct wp_fractional_scale_v1 *f, uint32_t scale) {
    (void)f;
    ((Overlay *)data)->display->facts.preferredScale120 = (int32_t)scale;
}
static const struct wp_fractional_scale_v1_listener scale_listener = {.preferred_scale = preferred_scale};

static void cancel_animation(Overlay *o) {
    arpino_destroy_expansion(o->expansion);
    o->expansion = NULL;
    arpino_destroy_selection(o->selection);
    o->selection = NULL;
    if (o->frame) wl_callback_destroy(o->frame);
    o->frame = NULL;
    if (o->finished) o->finished->busy = 0;
    o->finished = NULL;
}

static void attach(Overlay *o, Buffer *b) {
    wl_surface_attach(o->surface, b->buffer, 0, 0);
    wl_surface_damage_buffer(o->surface, 0, 0, b->width, b->height);
    wl_surface_commit(o->surface);
    b->busy = 1;
}

static void frame_done(void *data, struct wl_callback *callback, uint32_t time) {
    (void)time;
    Overlay *o = data;
    wl_callback_destroy(callback);
    o->frame = NULL; // draw outside the dispatch callback, never inside settle()
}
static const struct wl_callback_listener frame_listener = {.done = frame_done};

/* Never wait for an animation buffer. The normal frame is already drawn and
   can always be committed immediately if any optional step fails. */
static int draw_animation(Overlay *o, uint64_t now) {
    Buffer *source = o->finished;
    int w = source->width, h = source->height;
    Buffer *next = take_buffer(o->display, w, h, w * 4, (int)source->size);
    if (!next) return 0;
    if (!o->expansion) memcpy(next->pixels, source->pixels, source->size);
    cairo_surface_t *surface = cairo_image_surface_create_for_data(next->pixels, CAIRO_FORMAT_ARGB32, w, h, w * 4);
    cairo_t *cr = cairo_create(surface);
    if (o->selection) {
        arpino_draw_selection(cr, o->selection, (double)(now - o->started) / 1e6);
    } else {
        ArpinoOpeningMask mask;
        double t = (double)(now - o->started) / (double)(o->finishAt - o->started);
        if (o->expansion) arpino_draw_expansion(cr, o->expansion, t);
        arpino_opening_mask(&mask, &o->opening, w, h, t);
        cairo_set_operator(cr, CAIRO_OPERATOR_DEST_IN);
        for (int i = 0; i < mask.count; ++i) {
            const ArpinoOpeningRect *area = &mask.rects[i];
            if (area->alpha >= 1) continue;
            cairo_save(cr);
            cairo_rectangle(cr, area->x, area->y, area->width, area->height);
            cairo_clip(cr);
            cairo_set_source_rgba(cr, 0, 0, 0, area->alpha);
            cairo_paint(cr);
            cairo_restore(cr);
        }
    }
    int failed = cairo_status(cr) != CAIRO_STATUS_SUCCESS;
    cairo_destroy(cr);
    cairo_surface_flush(surface);
    cairo_surface_destroy(surface);
    if (failed || arpino_now() >= o->finishAt) return 0;
    o->frame = wl_surface_frame(o->surface);
    if (!o->frame || wl_callback_add_listener(o->frame, &frame_listener, o) != 0) return 0;
    o->nextFrame = now + 12000000; // cap work on high refresh rate displays
    attach(o, next);
    ++o->display->facts.animationFrames;
    return 1;
}

static int free_slots(ArpinoDisplay *d) {
    int count = 0;
    for (int i = 0; i < BUFFER_COUNT; ++i) if (!d->buffers[i].busy) ++count;
    return count;
}

static int can_advance(Overlay *o) {
    // A frame callback can arrive before wl_buffer.release. In that case
    // let release wake the event loop. Never spin on a past frame deadline.
    return !o->frame && free_slots(o->display) != 0;
}

uint64_t arpino_display_animation_deadline(ArpinoDisplay *d) {
    uint64_t deadline = UINT64_MAX;
    Overlay *o;
    wl_list_for_each(o, &d->overlays, link) {
        if (!o->finished) continue;
        if (o->finishAt < deadline) deadline = o->finishAt;
        if (can_advance(o) && o->nextFrame < deadline) deadline = o->nextFrame;
    }
    return deadline == UINT64_MAX ? UINT64_MAX : (deadline + 999) / 1000;
}

static int advance_animations(ArpinoDisplay *d) {
    Overlay *o;
    wl_list_for_each(o, &d->overlays, link) {
        if (!o->finished) continue;
        if (o->closed) { cancel_animation(o); continue; }
        uint64_t now = arpino_now();
        if (now < o->finishAt && (!can_advance(o) || now < o->nextFrame)) continue;
        if (now >= o->finishAt || !draw_animation(o, now)) {
            Buffer *finished = o->finished;
            cancel_animation(o);
            attach(o, finished);
        }
        if (wl_display_flush(d->display) < 0 && errno != EAGAIN) return -EPIPE;
    }
    return 0;
}

static void destroy_overlay(Overlay *o) {
    cancel_animation(o);
    wl_list_remove(&o->link);
    if (o->effect) ext_background_effect_surface_v1_destroy(o->effect);
    if (o->fractional) wp_fractional_scale_v1_destroy(o->fractional);
    if (o->viewport) wp_viewport_destroy(o->viewport);
    if (o->layer) zwlr_layer_surface_v1_destroy(o->layer);
    wl_surface_destroy(o->surface);
    free(o);
}

static Overlay *create_overlay(ArpinoDisplay *d, const char *name) {
    Output *output = NULL, *each;
    wl_list_for_each(each, &d->outputs, link) if (!strcmp(each->info.name, name)) output = each;
    if (!output) return NULL;
    Overlay *o = calloc(1, sizeof *o);
    if (!o) return NULL;
    o->display = d;
    snprintf(o->output, sizeof o->output, "%s", name);
    o->surface = wl_compositor_create_surface(d->compositor);
    if (!o->surface) { free(o); return NULL; }
    wl_list_insert(&d->overlays, &o->link);
    /* An empty input region: every click goes to what is below. */
    struct wl_region *nothing = wl_compositor_create_region(d->compositor);
    if (!nothing) { destroy_overlay(o); return NULL; } /* it would take the clicks */
    wl_surface_set_input_region(o->surface, nothing);
    wl_region_destroy(nothing);
    o->viewport = wp_viewporter_get_viewport(d->viewporter, o->surface);
    if (d->scales) {
        o->fractional = wp_fractional_scale_manager_v1_get_fractional_scale(d->scales, o->surface);
        if (o->fractional) wp_fractional_scale_v1_add_listener(o->fractional, &scale_listener, o);
    }
    /* KWin uses this scope as a window type. Its notification effect slides
       a new grid off its targets, even while a selection is being made.
       A utility layer keeps the content at the actual click coordinates. */
    o->layer = zwlr_layer_shell_v1_get_layer_surface(
        d->layers, o->surface, output->output, ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY, "utility");
    if (!o->viewport || !o->layer) { destroy_overlay(o); return NULL; }
    zwlr_layer_surface_v1_add_listener(o->layer, &layer_listener, o);
    zwlr_layer_surface_v1_set_size(o->layer, 0, 0);
    zwlr_layer_surface_v1_set_anchor(o->layer,
        ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP | ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM
            | ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT | ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT);
    zwlr_layer_surface_v1_set_exclusive_zone(o->layer, -1);
    zwlr_layer_surface_v1_set_keyboard_interactivity(
        o->layer, ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE);
    wl_surface_commit(o->surface);
    if (settle(d) < 0 || !o->configured || o->closed) {
        destroy_overlay(o);
        return NULL;
    }
    return o;
}

/* This is a compositor effect, without reading or retaining screen pixels.
   The region is in surface units. Replace or clear it before the very same
   commit as the new drawing, including the transition to Free Mode. */
static void set_blur(Overlay *o, ArpinoBlurRegion blur) {
    ArpinoDisplay *d = o->display;
    d->facts.canBlur = d->effects && (d->effectsCapabilities & EXT_BACKGROUND_EFFECT_MANAGER_V1_CAPABILITY_BLUR);
    d->facts.requestedBlur = 0;
    struct wl_region *region = NULL;
    if (d->facts.canBlur && blur.width > 0 && blur.height > 0) {
        if (!o->effect) o->effect = ext_background_effect_manager_v1_get_background_effect(d->effects, o->surface);
        if (o->effect) region = wl_compositor_create_region(d->compositor);
        if (region) {
            wl_region_add(region, blur.x, blur.y, blur.width, blur.height);
            d->facts.requestedBlur = 1;
        }
    }
    if (o->effect) ext_background_effect_surface_v1_set_blur_region(o->effect, region);
    if (region) wl_region_destroy(region);
}

int arpino_overlay_show(ArpinoDisplay *d, const char *name, double scale,
                        const ArpinoDrawCommand *commands, int count, const ArpinoGridOpening *opening,
                        ArpinoBlurRegion blur) {
    uint64_t start = arpino_now();
    Overlay *o = NULL, *each, *next;
    wl_list_for_each_safe(each, next, &d->overlays, link) {
        if (each->closed) destroy_overlay(each);
        else if (!strcmp(each->output, name)) o = each;
    }
    int first = o == NULL;
    if (!o) o = create_overlay(d, name);
    if (!o) return -ENODEV;
    cancel_animation(o);
    d->facts.animationFrames = 0;
    int32_t width, height, stride, bytes;
    int failed = arpino_buffer_size(o->width, o->height, scale, &width, &height, &stride, &bytes);
    if (failed) return failed;
    Buffer *b = take_buffer(d, width, height, stride, bytes);
    if (!b) {
        if (settle(d) < 0) return -EPIPE;   /* a buffer may come back now */
        b = take_buffer(d, width, height, stride, bytes);
    }
    if (!b) return -ENOMEM;
    b->containsSample = count > 0 && commands[0].kind == ARPINO_DRAW_LOUPE;
    failed = arpino_render(commands, count, width, height, b->pixels, stride);
    if (failed) return failed;
    uint64_t drawn = arpino_now();
    wp_viewport_set_destination(o->viewport, (int32_t)o->width, (int32_t)o->height);
    set_blur(o, blur);
    // A status or guidance update over the same cell must not restart
    // its pulse. An opening and a selection never run at the same time.
    int duration = 0;
    if (first && arpino_opening_valid(opening, width, height) && free_slots(d) >= 3) {
        o->opening = *opening;
        if (!opening->buckets) o->expansion = arpino_prepare_expansion(commands, count, opening, width, height);
        if (opening->buckets || o->expansion) duration = opening->milliseconds;
    }
    int selected = 0;
    for (int i = 0; i < count; ++i) {
        const ArpinoDrawCommand *c = &commands[i];
        if (c->kind != ARPINO_DRAW_SELECTION) continue;
        selected = 1;
        int changed = !o->selected || c->x != o->selectedX || c->y != o->selectedY ||
                      c->width != o->selectedWidth || c->height != o->selectedHeight;
        o->selectedX = c->x;
        o->selectedY = c->y;
        o->selectedWidth = c->width;
        o->selectedHeight = c->height;
        if (changed && !duration && c->selection.pulseMilliseconds > 0 && free_slots(d) >= 2) {
            o->selection = arpino_prepare_selection(commands, count, i, width, height);
            if (o->selection) duration = c->selection.pulseMilliseconds;
        }
        break;
    }
    o->selected = selected;
    if (duration > 0) {
        o->finished = b;
        b->busy = 1;
        o->started = drawn;
        o->finishAt = drawn + (uint64_t)duration * 1000000;
        if (!draw_animation(o, drawn)) cancel_animation(o);
    }
    if (!o->finished) attach(o, b);
    if ((failed = settle(d)) < 0) return failed;
    if (o->closed) return -ENODEV;
    d->facts.bufferWidth = width;
    d->facts.bufferHeight = height;
    d->facts.surfaceWidth = (int32_t)o->width;
    d->facts.surfaceHeight = (int32_t)o->height;
    d->facts.drawMilliseconds = (double)(drawn - start) / 1e6;
    d->facts.commitMilliseconds = (double)(arpino_now() - drawn) / 1e6;
    return 0;
}

int arpino_overlay_hide(ArpinoDisplay *d, const char *keep) {
    Overlay *o, *next;
    wl_list_for_each_safe(o, next, &d->overlays, link) {
        if (keep && !strcmp(o->output, keep)) continue;
        destroy_overlay(o);
        d->hideUnconfirmed = 1;
    }
    if (!d->hideUnconfirmed) return 0;
    int failed = settle(d);
    if (!failed) d->hideUnconfirmed = 0;
    return failed;
}

int arpino_overlay_count(ArpinoDisplay *d) { return wl_list_length(&d->overlays); }

void arpino_overlay_facts(ArpinoDisplay *d, ArpinoOverlayFacts *facts) {
    *facts = d->facts;
    Overlay *o;
    wl_list_for_each(o, &d->overlays, link) {
        if (o->selection) facts->isSelecting = 1;
        else if (o->finished) facts->isOpening = 1;
    }
}

void arpino_display_close(ArpinoDisplay *d) {
    forget_seat(d);
    Overlay *o, *nextOverlay;
    wl_list_for_each_safe(o, nextOverlay, &d->overlays, link) destroy_overlay(o);
    Output *output, *nextOutput;
    wl_list_for_each_safe(output, nextOutput, &d->outputs, link) destroy_output(output);
    for (int i = 0; i < BUFFER_COUNT; i++) free_buffer(&d->buffers[i]);
    if (d->xdgOutputs) zxdg_output_manager_v1_destroy(d->xdgOutputs);
    if (d->effects) ext_background_effect_manager_v1_destroy(d->effects);
    if (d->scales) wp_fractional_scale_manager_v1_destroy(d->scales);
    if (d->viewporter) wp_viewporter_destroy(d->viewporter);
    if (d->layers) zwlr_layer_shell_v1_destroy(d->layers);
    if (d->shm) wl_shm_destroy(d->shm);
    if (d->compositor) wl_compositor_destroy(d->compositor);
    if (d->registry) wl_registry_destroy(d->registry);
    wl_display_disconnect(d->display);
    free(d);
}
