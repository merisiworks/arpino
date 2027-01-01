#define _GNU_SOURCE
#include "arpino_linux.h"

#include <cairo.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <systemd/sd-bus.h>
#include <unistd.h>

#define CALL_USEC 2000000ull
#define ITEM_PATH "/StatusNotifierItem"
#define ITEM_INTERFACE "org.kde.StatusNotifierItem"
#define MENU_PATH "/MenuBar"
#define MENU_INTERFACE "com.canonical.dbusmenu"
#define MAX_ITEMS 72
#define KEYBOARD_SERVICE "org.kde.keyboard"
#define KEYBOARD_INTERFACE "org.kde.KeyboardLayouts"

typedef struct {
    int32_t id;
    int enabled;
    char title[256];
} Item;

struct ArpinoBus {
    sd_bus *user, *system;
    ArpinoFactHandler handler;
    void *context;
    char session[256];
    int inhibitor;
    uint64_t retryAt; /* usec; the state could not be read, so it is asked again then */
    int snapshot;     /* read whole, to be reported once no later news waits; -1: none */
    /* Tray */
    int trayShown;
    ArpinoTrayIcon icon;
    char tooltip[256];
    Item items[MAX_ITEMS];
    int count;
    uint32_t revision;
};

static void report(ArpinoBus *b, int fact, int value) { b->handler(b->context, fact, value); }

/* Something that must stop Arpino is told at once, whatever else is still to
   be asked, and takes back a good state that was read before it. */
static void block(ArpinoBus *b, int why) {
    b->snapshot = -1;
    report(b, ARPINO_FACT_BLOCKED, why);
}

/* ---- Session facts ------------------------------------------------------ */

static int read_flag(ArpinoBus *b, const char *path, const char *interface, const char *name, int *value) {
    sd_bus_error error = SD_BUS_ERROR_NULL;
    int result = sd_bus_get_property_trivial(b->system, "org.freedesktop.login1", path, interface, name,
                                             &error, 'b', value);
    sd_bus_error_free(&error);
    return result;
}

static int read_session_flag(ArpinoBus *b, const char *name, int *value) {
    return read_flag(b, b->session, "org.freedesktop.login1.Session", name, value);
}

static int read_lock_screen(ArpinoBus *b, int *value) {
    sd_bus_message *reply = NULL;
    int r = sd_bus_call_method(b->user, "org.freedesktop.ScreenSaver", "/ScreenSaver",
                               "org.freedesktop.ScreenSaver", "GetActive", NULL, &reply, "");
    if (r >= 0) r = sd_bus_message_read(reply, "b", value);
    sd_bus_message_unref(reply);
    return r;
}

#define RETRY_USEC 1000000ull

/* Reads everything afresh. What cannot be read is not guessed: the state then
   counts as unknown, which the app treats like a locked screen, until a later
   reading succeeds. Only a whole reading can let Arpino act again. */
static void report_session(ArpinoBus *b) {
    int locked = 1, active = 0, covered = 1, sleeping = 1;
    b->snapshot = -1;
    b->retryAt = 0;
    int r = read_session_flag(b, "LockedHint", &locked);
    if (r >= 0 && locked) block(b, ARPINO_BLOCKED_LOCKED_HINT);
    if (r >= 0) r = read_session_flag(b, "Active", &active);
    if (r >= 0 && !active) block(b, ARPINO_BLOCKED_INACTIVE);
    /* Arpino may have been started while the machine goes to sleep. */
    if (r >= 0)
        r = read_flag(b, "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PreparingForSleep", &sleeping);
    if (r >= 0 && sleeping) block(b, ARPINO_BLOCKED_SLEEPING);
    if (r >= 0) r = read_lock_screen(b, &covered);
    if (r < 0) {
        b->retryAt = arpino_now() / 1000 + RETRY_USEC;
        block(b, ARPINO_BLOCKED_UNKNOWN);
        return;
    }
    if (covered) block(b, ARPINO_BLOCKED_SCREEN_SAVER);
    b->snapshot = (locked ? ARPINO_BLOCKED_LOCKED_HINT : 0) | (active ? 0 : ARPINO_BLOCKED_INACTIVE)
        | (covered ? ARPINO_BLOCKED_SCREEN_SAVER : 0) | (sleeping ? ARPINO_BLOCKED_SLEEPING : 0);
}

/* The signal carries the new values, so nothing has to be asked first. */
static int on_session_properties(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    const char *name;
    int concerns = 0, value;
    int r = sd_bus_message_skip(m, "s");
    if (r >= 0) r = sd_bus_message_enter_container(m, 'a', "{sv}");
    while (r >= 0 && (r = sd_bus_message_enter_container(m, 'e', "sv")) > 0) {
        r = sd_bus_message_read(m, "s", &name);
        int isLock = r >= 0 && !strcmp(name, "LockedHint"), isActive = r >= 0 && !strcmp(name, "Active");
        if (isLock || isActive) {
            concerns = 1;
            r = sd_bus_message_read(m, "v", "b", &value);
            if (r >= 0 && isLock && value) block(data, ARPINO_BLOCKED_LOCKED_HINT);
            if (r >= 0 && isActive && !value) block(data, ARPINO_BLOCKED_INACTIVE);
        } else if (r >= 0) r = sd_bus_message_skip(m, "v");
        if (r >= 0) r = sd_bus_message_exit_container(m);
    }
    if (r >= 0) r = sd_bus_message_exit_container(m);
    if (r >= 0) r = sd_bus_message_enter_container(m, 'a', "s");
    while (r >= 0 && (r = sd_bus_message_read(m, "s", &name)) > 0)
        if (!strcmp(name, "LockedHint") || !strcmp(name, "Active")) {
            /* It changed, but not said to what. */
            concerns = 1;
            block(data, ARPINO_BLOCKED_UNKNOWN);
        }
    if (r < 0) block(data, ARPINO_BLOCKED_UNKNOWN);
    if (r < 0 || concerns) report_session(data);
    return 0;
}

static int on_session_removed(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    ArpinoBus *b = data;
    const char *id, *path;
    if (sd_bus_message_read(m, "so", &id, &path) >= 0 && strcmp(path, b->session)) return 0;
    block(b, ARPINO_BLOCKED_UNKNOWN);
    report_session(b);
    return 0;
}

static void take_inhibitor(ArpinoBus *b) {
    if (b->inhibitor >= 0) return;
    sd_bus_message *reply = NULL;
    sd_bus_error error = SD_BUS_ERROR_NULL;
    int fd = -1;
    if (sd_bus_call_method(b->system, "org.freedesktop.login1", "/org/freedesktop/login1",
                           "org.freedesktop.login1.Manager", "Inhibit", &error, &reply, "ssss", "sleep",
                           "Arpino", "Letting go of the keyboard first", "delay") >= 0
        && sd_bus_message_read(reply, "h", &fd) >= 0)
        b->inhibitor = fcntl(fd, F_DUPFD_CLOEXEC, 3);
    sd_bus_message_unref(reply);
    sd_bus_error_free(&error);
}

void arpino_bus_sleep_ready(ArpinoBus *b) {
    if (b->inhibitor >= 0) close(b->inhibitor);
    b->inhibitor = -1;
}

/* The login service or the lock screen came or went. */
static int on_service(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    const char *name, *old, *new;
    /* A login service that has just started never says that a sleep announced
       by the one before it is over, and that it knows of none does not mean
       that. So the sleep stays (see LinuxSessionFacts.isWaitingForWake). */
    if (sd_bus_message_read(m, "sss", &name, &old, &new) >= 0 && *new && !strcmp(name, "org.freedesktop.login1")) {
        /* Nor does it know that sleep has to wait until Arpino has let go. */
        arpino_bus_sleep_ready(data);
        take_inhibitor(data);
    }
    block(data, ARPINO_BLOCKED_UNKNOWN);
    report_session(data);
    return 0;
}

static int on_sleep(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    int starting = 1;
    /* One that cannot be understood is no word that the machine is awake. */
    if (sd_bus_message_read(m, "b", &starting) < 0 || starting) block(data, ARPINO_BLOCKED_SLEEPING);
    else {
        /* Awake. Whether the screen is locked by now has to be read first. */
        report(data, ARPINO_FACT_AWAKE, 0);
        take_inhibitor(data);
        report_session(data);
    }
    return 0;
}

void arpino_bus_read_again(ArpinoBus *b) { report_session(b); }

static int on_shutdown(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    int starting = 0;
    if (sd_bus_message_read(m, "b", &starting) >= 0 && starting) report(data, ARPINO_FACT_SHUTTING_DOWN, 1);
    return 0;
}

static int on_screen_saver(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    int active = 1;
    /* A lock counts at once. An unlock counts only if it is still true. */
    if (sd_bus_message_read(m, "b", &active) < 0 || active) block(data, ARPINO_BLOCKED_SCREEN_SAVER);
    if (!active) report_session(data);
    return 0;
}

static int on_kde_settings(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)m; (void)e;
    report(data, ARPINO_FACT_APPEARANCE_CHANGED, 0);
    return 0;
}

/* Wayland supplies the map but only tells the focused client its current
   group. Arpino never takes focus. Ask KWin asynchronously at startup and
   when the set of layouts changes, then follow its layoutChanged signal. */
static int keyboard_layout(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    uint32_t index;
    if (sd_bus_message_read(m, "u", &index) > 0 && index <= INT32_MAX)
        report(data, ARPINO_FACT_KEYBOARD_LAYOUT, (int)index);
    return 0;
}

static int read_keyboard_layout(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)m; (void)e;
    ArpinoBus *b = data;
    sd_bus_call_method_async(b->user, NULL, KEYBOARD_SERVICE, "/Layouts", KEYBOARD_INTERFACE,
                             "getLayout", keyboard_layout, b, "");
    return 0;
}

/* 1 when `path` is a graphical login of this person, 0 when it is not. */
static int is_own_desktop(ArpinoBus *b, const char *path) {
    static const char service[] = "org.freedesktop.login1", interface[] = "org.freedesktop.login1.Session";
    char *type = NULL, *class = NULL;
    uint32_t user = UINT32_MAX;
    sd_bus_message *reply = NULL;
    int r = sd_bus_get_property(b->system, service, path, interface, "User", NULL, &reply, "(uo)");
    if (r >= 0) r = sd_bus_message_read(reply, "(uo)", &user, NULL);
    sd_bus_message_unref(reply);
    if (r >= 0) r = sd_bus_get_property_string(b->system, service, path, interface, "Type", NULL, &type);
    if (r >= 0) r = sd_bus_get_property_string(b->system, service, path, interface, "Class", NULL, &class);
    if (r >= 0) r = user == getuid() && !strcmp(type, "wayland") && !strcmp(class, "user");
    free(type);
    free(class);
    return r;
}

/* The desktop login that Arpino belongs to. The session named in the
   environment may be another one (a remote shell, an old login), so it is
   believed only if it is a desktop of this person, as is what logind calls the
   person's display. If those are two different desktops, it is not known
   whose lock screen counts, and Arpino does not start. */
static int find_session(ArpinoBus *b) {
    const char *id = getenv("XDG_SESSION_ID"), *path = NULL, *name = NULL;
    char named[256] = "", display[256] = "", user[96];
    sd_bus_message *reply = NULL;
    if (id && *id
        && sd_bus_call_method(b->system, "org.freedesktop.login1", "/org/freedesktop/login1",
                              "org.freedesktop.login1.Manager", "GetSession", NULL, &reply, "s", id) >= 0
        && sd_bus_message_read(reply, "o", &path) >= 0 && is_own_desktop(b, path) > 0
        && snprintf(named, sizeof named, "%s", path) >= (int)sizeof named)
        named[0] = 0;
    reply = sd_bus_message_unref(reply);
    snprintf(user, sizeof user, "/org/freedesktop/login1/user/_%u", (unsigned)getuid());
    if (sd_bus_get_property(b->system, "org.freedesktop.login1", user, "org.freedesktop.login1.User",
                            "Display", NULL, &reply, "(so)") >= 0
        && sd_bus_message_read(reply, "(so)", &name, &path) >= 0 && *name && is_own_desktop(b, path) > 0
        && snprintf(display, sizeof display, "%s", path) >= (int)sizeof display)
        display[0] = 0;
    sd_bus_message_unref(reply);
    if (*named && *display && strcmp(named, display)) return -ENOTUNIQ;
    if (!*named && !*display) return -ENOENT;
    snprintf(b->session, sizeof b->session, "%s", *named ? named : display);
    return 0;
}

/* ---- Tray icon ---------------------------------------------------------- */

/* The unboxed Mac StatusIcon. Trace the hand in the 1024 px AppIcon's
   coordinates so it stays smooth at fractional panel scales. */
static void hand_path(cairo_t *cr) {
    cairo_move_to(cr, 709, 210);
    cairo_curve_to(cr, 718, 210, 722, 218, 729, 232);
    cairo_curve_to(cr, 741, 257, 754, 294, 760, 318);
    cairo_curve_to(cr, 766, 341, 767, 446, 768, 498);
    cairo_curve_to(cr, 769, 516, 753, 561, 733, 666);
    cairo_curve_to(cr, 723, 720, 714, 744, 689, 795);
    cairo_curve_to(cr, 670, 832, 683, 877, 649, 877);
    cairo_curve_to(cr, 615, 877, 625, 842, 519, 838);
    cairo_curve_to(cr, 502, 838, 487, 803, 505, 791);
    cairo_curve_to(cr, 539, 770, 612, 746, 584, 677);
    cairo_curve_to(cr, 566, 636, 568, 610, 538, 531);
    cairo_curve_to(cr, 525, 497, 527, 478, 505, 427);
    cairo_curve_to(cr, 490, 391, 491, 382, 505, 369);
    cairo_curve_to(cr, 515, 361, 551, 376, 565, 394);
    cairo_curve_to(cr, 583, 418, 585, 460, 597, 492);
    cairo_curve_to(cr, 607, 522, 650, 519, 655, 498);
    cairo_curve_to(cr, 660, 452, 704, 436, 700, 348);
    cairo_curve_to(cr, 698, 326, 683, 292, 688, 244);
    cairo_curve_to(cr, 689, 222, 699, 210, 709, 210);
    cairo_close_path(cr);
}

/* StatusNotifierItem pixmaps have no template tint. Use the KDE palette
   with a fine contrasting edge for translucent or custom panels. */
static void fill_mark(cairo_t *cr, int darkInk, double opacity) {
    double ink = darkInk ? 0.13 : 1;
    double edge = darkInk ? 1 : 0;
    cairo_set_source_rgba(cr, edge, edge, edge, 0.4 * opacity);
    cairo_set_line_width(cr, 32);
    cairo_stroke_preserve(cr);
    cairo_set_source_rgba(cr, ink, ink, ink, opacity);
    cairo_fill(cr);
}

static void draw_icon(uint8_t *out, int size, ArpinoTrayIcon icon) {
    /* ArpinoMarkDots from MenuStatusPresentation.swift, in the same
       top-left coordinate system as the hand. */
    static const double dots[][2] = {
        {492, 194}, {302, 236}, {419, 318}, {604, 306},
        {304, 433}, {430, 506}, {317, 589}
    };
    int stride = size * 4;
    uint8_t *pixels = calloc((size_t)size, (size_t)stride);
    if (!pixels) { memset(out, 0, (size_t)size * (size_t)stride); return; }
    cairo_surface_t *surface = cairo_image_surface_create_for_data(pixels, CAIRO_FORMAT_ARGB32, size, size, stride);
    cairo_t *cr = cairo_create(surface);
    /* The artwork is 730 units tall. Leave one pixel above and below
       the 14 x 20 point mark on a 22 px panel. */
    cairo_translate(cr, size / 2.0, size / 2.0);
    cairo_scale(cr, size / 803.0, size / 803.0);
    cairo_translate(cr, -512, -512);
    hand_path(cr);
    fill_mark(cr, icon.darkInk, 1);
    for (size_t i = 0; i < sizeof dots / sizeof dots[0]; i++) {
        cairo_new_sub_path(cr);
        cairo_arc(cr, dots[i][0], dots[i][1], 46.55, 0, 2 * M_PI);
    }
    fill_mark(cr, icon.darkInk, icon.solidDots ? 1 : 0.35);
    if (icon.attention) {
        /* Leave both fingers and all seven dots visible. */
        cairo_arc(cr, 317, 786, 102, 0, 2 * M_PI);
        cairo_set_source_rgba(cr, 0, 0, 0, 0.55);
        cairo_stroke_preserve(cr);
        cairo_set_source_rgb(cr, 0.95, 0.35, 0.2);
        cairo_fill(cr);
    }
    cairo_destroy(cr);
    cairo_surface_flush(surface);
    cairo_surface_destroy(surface);
    /* D-Bus wants straight alpha, ARGB bytes in that order. */
    for (int i = 0; i < size * size; i++) {
        uint32_t p;
        memcpy(&p, pixels + i * 4, 4);
        uint32_t a = p >> 24;
        out[i * 4] = (uint8_t)a;
        for (int c = 0; c < 3; c++) {
            uint32_t v = (p >> (16 - 8 * c)) & 0xFF;
            out[i * 4 + 1 + c] = (uint8_t)(a ? v * 255 / a : 0);
        }
    }
    free(pixels);
}

static int append_icon(sd_bus_message *m, ArpinoTrayIcon icon) {
    static const int sizes[] = {16, 22, 24, 32, 44, 48, 64};
    int r = sd_bus_message_open_container(m, 'a', "(iiay)");
    for (size_t i = 0; i < sizeof sizes / sizeof sizes[0] && r >= 0; i++) {
        int size = sizes[i];
        uint8_t *bytes = malloc((size_t)(size * size * 4));
        if (!bytes) return -ENOMEM;
        draw_icon(bytes, size, icon);
        r = sd_bus_message_open_container(m, 'r', "iiay");
        if (r >= 0) r = sd_bus_message_append(m, "ii", size, size);
        if (r >= 0) r = sd_bus_message_append_array(m, 'y', bytes, (size_t)(size * size * 4));
        if (r >= 0) r = sd_bus_message_close_container(m);
        free(bytes);
    }
    return r < 0 ? r : sd_bus_message_close_container(m);
}

static int item_property(sd_bus *bus, const char *path, const char *interface, const char *property,
                         sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)bus; (void)path; (void)interface; (void)e;
    ArpinoBus *b = data;
    if (!strcmp(property, "Category")) return sd_bus_message_append(m, "s", "ApplicationStatus");
    if (!strcmp(property, "Id")) return sd_bus_message_append(m, "s", "works.merisi.arpino");
    if (!strcmp(property, "Title")) return sd_bus_message_append(m, "s", "Arpino");
    if (!strcmp(property, "Status")) return sd_bus_message_append(m, "s", "Active");
    if (!strcmp(property, "WindowId")) return sd_bus_message_append(m, "i", 0);
    if (!strcmp(property, "ItemIsMenu")) return sd_bus_message_append(m, "b", 1);
    if (!strcmp(property, "Menu")) return sd_bus_message_append(m, "o", MENU_PATH);
    if (!strcmp(property, "IconPixmap")) return append_icon(m, b->icon);
    if (!strcmp(property, "ToolTip")) return sd_bus_message_append(m, "(sa(iiay)ss)", "", 0, b->tooltip, "");
    return sd_bus_message_append(m, "s", ""); /* the icon names: none */
}

static int item_method(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)data; (void)e;
    return sd_bus_reply_method_return(m, "");
}

static const sd_bus_vtable item_vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_PROPERTY("Category", "s", item_property, 0, 0),
    SD_BUS_PROPERTY("Id", "s", item_property, 0, 0),
    SD_BUS_PROPERTY("Title", "s", item_property, 0, 0),
    SD_BUS_PROPERTY("Status", "s", item_property, 0, 0),
    SD_BUS_PROPERTY("WindowId", "i", item_property, 0, 0),
    SD_BUS_PROPERTY("IconName", "s", item_property, 0, 0),
    SD_BUS_PROPERTY("IconPixmap", "a(iiay)", item_property, 0, 0),
    SD_BUS_PROPERTY("OverlayIconName", "s", item_property, 0, 0),
    SD_BUS_PROPERTY("AttentionIconName", "s", item_property, 0, 0),
    SD_BUS_PROPERTY("ToolTip", "(sa(iiay)ss)", item_property, 0, 0),
    SD_BUS_PROPERTY("ItemIsMenu", "b", item_property, 0, 0),
    SD_BUS_PROPERTY("Menu", "o", item_property, 0, 0),
    SD_BUS_METHOD("ContextMenu", "ii", "", item_method, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("Activate", "ii", "", item_method, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("SecondaryActivate", "ii", "", item_method, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("Scroll", "is", "", item_method, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_SIGNAL("NewIcon", "", 0),
    SD_BUS_SIGNAL("NewToolTip", "", 0),
    SD_BUS_SIGNAL("NewStatus", "s", 0),
    SD_BUS_VTABLE_END,
};

/* ---- Tray menu ------------------------------------------------------------ */

/* A menu can change while it is open. An old click must still name the
   same action, especially when the choice is Turn On / Turn Off. Use stable
   action ids. Only separators and disabled lines use their row numbers. */
static int menu_id(ArpinoBus *b, int position) {
    if (position == 0 || !b->items[position - 1].enabled) return position;
    return MAX_ITEMS + b->items[position - 1].id;
}

static int menu_position(ArpinoBus *b, int id) {
    for (int i = 0; i <= b->count; i++) if (menu_id(b, i) == id) return i;
    return -1;
}

static int append_item_properties(ArpinoBus *b, sd_bus_message *m, int position) {
    int r = sd_bus_message_open_container(m, 'a', "{sv}");
    if (r < 0) return r;
    if (position == 0) {
        r = sd_bus_message_append(m, "{sv}", "children-display", "s", "submenu");
    } else if (b->items[position - 1].id == 0) {
        r = sd_bus_message_append(m, "{sv}", "type", "s", "separator");
    } else {
        const Item *item = &b->items[position - 1];
        /* An underscore marks a shortcut letter, so a real one is doubled. */
        char label[sizeof item->title * 2];
        size_t n = 0;
        for (const char *c = item->title; *c; c++) {
            if (*c == '_') label[n++] = '_';
            label[n++] = *c;
        }
        label[n] = 0;
        r = sd_bus_message_append(m, "{sv}{sv}{sv}", "label", "s", label, "enabled", "b", item->enabled,
                                  "visible", "b", 1);
    }
    return r < 0 ? r : sd_bus_message_close_container(m);
}

static int append_item(ArpinoBus *b, sd_bus_message *m, int position, int withChildren) {
    int r = sd_bus_message_open_container(m, 'r', "ia{sv}av");
    if (r >= 0) r = sd_bus_message_append(m, "i", menu_id(b, position));
    if (r >= 0) r = append_item_properties(b, m, position);
    if (r >= 0) r = sd_bus_message_open_container(m, 'a', "v");
    for (int i = 1; withChildren && position == 0 && i <= b->count && r >= 0; i++) {
        r = sd_bus_message_open_container(m, 'v', "(ia{sv}av)");
        if (r >= 0) r = append_item(b, m, i, 0);
        if (r >= 0) r = sd_bus_message_close_container(m);
    }
    if (r >= 0) r = sd_bus_message_close_container(m);
    return r < 0 ? r : sd_bus_message_close_container(m);
}

static int menu_get_layout(sd_bus_message *m, void *data, sd_bus_error *e) {
    ArpinoBus *b = data;
    int parent = 0, depth = 0;
    int r = sd_bus_message_read(m, "ii", &parent, &depth);
    if (r < 0) return r;
    parent = menu_position(b, parent);
    if (parent < 0) return sd_bus_error_set(e, SD_BUS_ERROR_INVALID_ARGS, "No such item");
    sd_bus_message *reply = NULL;
    r = sd_bus_message_new_method_return(m, &reply);
    if (r >= 0) r = sd_bus_message_append(reply, "u", b->revision);
    if (r >= 0) r = append_item(b, reply, parent, depth != 0);
    if (r >= 0) r = sd_bus_send(NULL, reply, NULL);
    sd_bus_message_unref(reply);
    return r < 0 ? r : 1;
}

static int menu_get_group(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    ArpinoBus *b = data;
    sd_bus_message *reply = NULL;
    int r = sd_bus_message_new_method_return(m, &reply), id, asked = 0;
    if (r >= 0) r = sd_bus_message_open_container(reply, 'a', "(ia{sv})");
    if (r >= 0) r = sd_bus_message_enter_container(m, 'a', "i");
    int wanted[MAX_ITEMS + 1];
    int all = 1;
    while (r >= 0 && sd_bus_message_read(m, "i", &id) > 0) {
        all = 0;
        int position = menu_position(b, id);
        if (position >= 0 && asked <= MAX_ITEMS) wanted[asked++] = position;
    }
    if (r >= 0 && all) for (int i = 0; i <= b->count; i++) wanted[asked++] = i;
    for (int i = 0; i < asked && r >= 0; i++) {
        r = sd_bus_message_open_container(reply, 'r', "ia{sv}");
        if (r >= 0) r = sd_bus_message_append(reply, "i", menu_id(b, wanted[i]));
        if (r >= 0) r = append_item_properties(b, reply, wanted[i]);
        if (r >= 0) r = sd_bus_message_close_container(reply);
    }
    if (r >= 0) r = sd_bus_message_close_container(reply);
    if (r >= 0) r = sd_bus_send(NULL, reply, NULL);
    sd_bus_message_unref(reply);
    return r < 0 ? r : 1;
}

static int menu_get_property(sd_bus_message *m, void *data, sd_bus_error *e) {
    ArpinoBus *b = data;
    int id;
    const char *name;
    int r = sd_bus_message_read(m, "is", &id, &name);
    if (r < 0) return r;
    id = menu_position(b, id);
    if (id < 1) return sd_bus_error_set(e, SD_BUS_ERROR_INVALID_ARGS, "No such item");
    if (!strcmp(name, "enabled")) return sd_bus_reply_method_return(m, "v", "b", b->items[id - 1].enabled);
    return sd_bus_reply_method_return(m, "v", "s", !strcmp(name, "label") ? b->items[id - 1].title : "");
}

static int owns(ArpinoBus *b, const char *sender, const char *name) {
    const char *owner = NULL;
    sd_bus_message *reply = NULL;
    int is = sd_bus_call_method(b->user, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                "GetNameOwner", NULL, &reply, "s", name) >= 0
        && sd_bus_message_read(reply, "s", &owner) >= 0 && !strcmp(owner, sender);
    sd_bus_message_unref(reply);
    return is;
}

/* Only the desktop's tray may choose from the menu: the program that keeps the
   list of icons, or one that shows them. Both are known by their bus names.
   The bus lets any program of this person take such a name, so this stops
   mistakes and simple misuse, not a program that sets out to pose as the tray. */
static int is_tray(ArpinoBus *b, sd_bus_message *m) {
    const char *sender = sd_bus_message_get_sender(m);
    if (!sender) return 0;
    if (owns(b, sender, "org.kde.StatusNotifierWatcher")) return 1;
    char **names = NULL;
    int found = 0;
    if (sd_bus_list_names(b->user, &names, NULL) < 0) return 0;
    for (char **name = names; name && *name; name++) {
        if (!found && !strncmp(*name, "org.kde.StatusNotifierHost-", 27)) found = owns(b, sender, *name);
        free(*name);
    }
    free(names);
    return found;
}

static int refuse(sd_bus_message *m) {
    return sd_bus_reply_method_errorf(m, SD_BUS_ERROR_ACCESS_DENIED, "Only the system tray may do this");
}

static int choose(ArpinoBus *b, int id, const char *event) {
    int position = menu_position(b, id);
    if (strcmp(event, "clicked") || position < 1) return 0;
    return b->items[position - 1].enabled ? b->items[position - 1].id : 0;
}

static int menu_event(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    int id;
    const char *event;
    int r = sd_bus_message_read(m, "is", &id, &event);
    if (r < 0) return r;
    int chosen = choose(data, id, event);
    if (chosen > 0 && !is_tray(data, m)) return refuse(m);
    r = sd_bus_reply_method_return(m, "");
    if (chosen > 0) report(data, ARPINO_FACT_TRAY_ITEM, chosen);
    return r;
}

static int menu_event_group(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    int chosen = 0;
    int r = sd_bus_message_enter_container(m, 'a', "(isvu)");
    while (r >= 0 && sd_bus_message_enter_container(m, 'r', "isvu") > 0) {
        int id;
        const char *event;
        r = sd_bus_message_read(m, "is", &id, &event);
        if (r >= 0 && !chosen) chosen = choose(data, id, event);
        if (r >= 0) r = sd_bus_message_skip(m, "vu");
        if (r >= 0) r = sd_bus_message_exit_container(m);
    }
    if (r < 0) return r;
    if (chosen > 0 && !is_tray(data, m)) return refuse(m);
    r = sd_bus_reply_method_return(m, "ai", 0);
    if (chosen > 0) report(data, ARPINO_FACT_TRAY_ITEM, chosen);
    return r;
}

static int menu_about_to_show(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)data; (void)e;
    return sd_bus_reply_method_return(m, "b", 0);
}

static int menu_about_to_show_group(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)data; (void)e;
    return sd_bus_reply_method_return(m, "aiai", 0, 0);
}

static int menu_property(sd_bus *bus, const char *path, const char *interface, const char *property,
                         sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)bus; (void)path; (void)interface; (void)data; (void)e;
    if (!strcmp(property, "Version")) return sd_bus_message_append(m, "u", 3);
    if (!strcmp(property, "IconThemePath")) return sd_bus_message_append(m, "as", 0);
    return sd_bus_message_append(m, "s", !strcmp(property, "Status") ? "normal" : "ltr");
}

static const sd_bus_vtable menu_vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_PROPERTY("Version", "u", menu_property, 0, 0),
    SD_BUS_PROPERTY("TextDirection", "s", menu_property, 0, 0),
    SD_BUS_PROPERTY("Status", "s", menu_property, 0, 0),
    SD_BUS_PROPERTY("IconThemePath", "as", menu_property, 0, 0),
    SD_BUS_METHOD("GetLayout", "iias", "u(ia{sv}av)", menu_get_layout, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("GetGroupProperties", "aias", "a(ia{sv})", menu_get_group, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("GetProperty", "is", "v", menu_get_property, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("Event", "isvu", "", menu_event, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("EventGroup", "a(isvu)", "ai", menu_event_group, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("AboutToShow", "i", "b", menu_about_to_show, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("AboutToShowGroup", "ai", "aiai", menu_about_to_show_group, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_SIGNAL("ItemsPropertiesUpdated", "a(ia{sv})a(ias)", 0),
    SD_BUS_SIGNAL("LayoutUpdated", "ui", 0),
    SD_BUS_SIGNAL("ItemActivationRequested", "iu", 0),
    SD_BUS_VTABLE_END,
};

static void register_tray(ArpinoBus *b) {
    const char *own = NULL;
    if (sd_bus_get_unique_name(b->user, &own) < 0) return;
    /* No answer is waited for. Without a tray Arpino still works. */
    sd_bus_call_method_async(b->user, NULL, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
                             "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierItem", NULL, NULL, "s", own);
}

/* The panel started, or started again. */
static int on_watcher_owner(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    const char *name, *old, *new;
    if (sd_bus_message_read(m, "sss", &name, &old, &new) >= 0 && *new && ((ArpinoBus *)data)->trayShown)
        register_tray(data);
    return 0;
}

int arpino_tray_set(ArpinoBus *b, const char *tooltip, ArpinoTrayIcon icon,
                    const ArpinoTrayItem *items, int count) {
    if (count > MAX_ITEMS) return -E2BIG;
    int tooltipChanged = strncmp(b->tooltip, tooltip, sizeof b->tooltip - 1) != 0;
    snprintf(b->tooltip, sizeof b->tooltip, "%s", tooltip);
    int iconChanged = b->icon.darkInk != icon.darkInk || b->icon.solidDots != icon.solidDots
        || b->icon.attention != icon.attention;
    b->icon = icon;
    b->count = count;
    b->revision++;
    for (int i = 0; i < count; i++) {
        b->items[i].id = items[i].id;
        b->items[i].enabled = items[i].enabled != 0;
        snprintf(b->items[i].title, sizeof b->items[i].title, "%s", items[i].title ? items[i].title : "");
    }
    if (!b->trayShown) {
        int r = sd_bus_add_object_vtable(b->user, NULL, ITEM_PATH, ITEM_INTERFACE, item_vtable, b);
        if (r >= 0) r = sd_bus_add_object_vtable(b->user, NULL, MENU_PATH, MENU_INTERFACE, menu_vtable, b);
        if (r < 0) return r;
        b->trayShown = 1;
        register_tray(b);
        return 0;
    }
    if (iconChanged) sd_bus_emit_signal(b->user, ITEM_PATH, ITEM_INTERFACE, "NewIcon", "");
    if (tooltipChanged) sd_bus_emit_signal(b->user, ITEM_PATH, ITEM_INTERFACE, "NewToolTip", "");
    sd_bus_emit_signal(b->user, MENU_PATH, MENU_INTERFACE, "LayoutUpdated", "ui", b->revision, 0);
    return 0;
}

/* ---- Opening ---------------------------------------------------------------- */

int arpino_bus_open(ArpinoBus **out, ArpinoFactHandler handler, void *context, char *reason, size_t size) {
    ArpinoBus *b = calloc(1, sizeof *b);
    if (!b) { snprintf(reason, size, "out of memory"); return -ENOMEM; }
    b->handler = handler;
    b->context = context;
    b->inhibitor = -1;
    b->snapshot = -1;
    const char *step = "the session bus is not reachable";
    int r = sd_bus_open_user(&b->user);
    if (r < 0) goto failed;
    sd_bus_set_method_call_timeout(b->user, CALL_USEC);
    step = "the system bus is not reachable";
    r = sd_bus_open_system(&b->system);
    if (r < 0) goto failed;
    sd_bus_set_method_call_timeout(b->system, CALL_USEC);
    step = "the login session was not found";
    r = find_session(b);
    if (r == -ENOTUNIQ) step = "you are logged in to two desktops, and it is not clear whose lock screen counts";
    if (r < 0) goto failed;

    /* Subscribe first, read after, so a change in between is not missed. */
    step = "lock and session changes cannot be followed";
    r = sd_bus_match_signal(b->system, NULL, "org.freedesktop.login1", b->session,
                            "org.freedesktop.DBus.Properties", "PropertiesChanged", on_session_properties, b);
    if (r < 0) goto failed;
    r = sd_bus_match_signal(b->system, NULL, "org.freedesktop.login1", "/org/freedesktop/login1",
                            "org.freedesktop.login1.Manager", "PrepareForSleep", on_sleep, b);
    if (r < 0) goto failed;
    r = sd_bus_match_signal(b->system, NULL, "org.freedesktop.login1", "/org/freedesktop/login1",
                            "org.freedesktop.login1.Manager", "PrepareForShutdown", on_shutdown, b);
    if (r < 0) goto failed;
    r = sd_bus_match_signal(b->user, NULL, "org.freedesktop.ScreenSaver", NULL,
                            "org.freedesktop.ScreenSaver", "ActiveChanged", on_screen_saver, b);
    if (r < 0) goto failed;
    r = sd_bus_match_signal(b->system, NULL, "org.freedesktop.login1", "/org/freedesktop/login1",
                            "org.freedesktop.login1.Manager", "SessionRemoved", on_session_removed, b);
    if (r < 0) goto failed;
    r = sd_bus_add_match(b->user, NULL,
                         "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',"
                         "arg0='org.freedesktop.ScreenSaver'", on_service, b);
    if (r < 0) goto failed;
    r = sd_bus_add_match(b->system, NULL,
                         "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',"
                         "arg0='org.freedesktop.login1'", on_service, b);
    if (r < 0) goto failed;
    report_session(b); /* may be unknown for now */

    sd_bus_match_signal(b->user, NULL, NULL, "/kdeglobals", "org.kde.kconfig.notify", "ConfigChanged",
                        on_kde_settings, b);
    sd_bus_match_signal(b->user, NULL, KEYBOARD_SERVICE, "/Layouts", KEYBOARD_INTERFACE,
                        "layoutChanged", keyboard_layout, b);
    sd_bus_match_signal(b->user, NULL, KEYBOARD_SERVICE, "/Layouts", KEYBOARD_INTERFACE,
                        "layoutListChanged", read_keyboard_layout, b);
    read_keyboard_layout(NULL, b, NULL);
    sd_bus_add_match(b->user, NULL,
                     "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',"
                     "arg0='org.kde.StatusNotifierWatcher'", on_watcher_owner, b);
    take_inhibitor(b);
    if ((r = arpino_bus_process(b)) < 0) goto failed;
    *out = b;
    return 0;
failed:
    if (r == -ENOTUNIQ || r == -ENOENT) snprintf(reason, size, "%s", step);
    else snprintf(reason, size, "%s (%s)", step, strerror(-r));
    arpino_bus_close(b);
    return r;
}

void arpino_bus_close(ArpinoBus *b) {
    arpino_bus_sleep_ready(b);
    sd_bus_flush_close_unref(b->user);
    sd_bus_flush_close_unref(b->system);
    free(b);
}

static int poll_info(sd_bus *bus, int *fd, int *events, uint64_t *timeout) {
    *fd = sd_bus_get_fd(bus);
    *events = sd_bus_get_events(bus);
    uint64_t own = UINT64_MAX;
    sd_bus_get_timeout(bus, &own);
    if (own < *timeout) *timeout = own;
    return *fd < 0 ? *fd : *events < 0 ? *events : 0;
}

int arpino_bus_poll_info(ArpinoBus *b, int fds[2], int events[2], uint64_t *timeout) {
    *timeout = UINT64_MAX;
    int first = poll_info(b->user, &fds[0], &events[0], timeout);
    int second = poll_info(b->system, &fds[1], &events[1], timeout);
    if (b->retryAt && b->retryAt < *timeout) *timeout = b->retryAt;
    return first < 0 ? first : second;
}

int arpino_bus_process(ArpinoBus *b) {
    int r;
    while ((r = sd_bus_process(b->user, NULL)) > 0) {}
    if (r < 0) return r;
    while ((r = sd_bus_process(b->system, NULL)) > 0) {}
    if (r < 0) return r;
    if (b->retryAt && arpino_now() / 1000 >= b->retryAt) report_session(b);
    if (b->snapshot >= 0) {
        /* News that came while it was being read counts first. */
        while ((r = sd_bus_process(b->user, NULL)) > 0) {}
        if (r < 0) return r;
        while ((r = sd_bus_process(b->system, NULL)) > 0) {}
        if (r < 0) return r;
        int snapshot = b->snapshot;
        b->snapshot = -1;
        if (snapshot >= 0) report(b, ARPINO_FACT_WHOLE_STATE, snapshot);
    }
    return 0;
}

/* ---- Cursor position -------------------------------------------------------- */

struct ArpinoCursorLink {
    sd_bus *bus;
    ArpinoCursorHandler handler;
    ArpinoWindowHandler window;
    ArpinoFrontAppHandler frontApp;
    void *context;
    char script[256];
    int file; /* the script, locked for as long as this Arpino lives */
    char plugin[48];
    char kwin[64]; /* the compositor's own bus name: nobody else is believed */
    int running;
    int asked; /* positive for a cursor question, negative for a window, 0 for keepalive */
    /* The script's call that waits for the next question. */
    sd_bus_message *waiting;
    uint64_t since; /* usec; since when that call waits, or the script owes one */
};

#define CURSOR_PATH "/works/merisi/arpino/Cursor"
#define CURSOR_INTERFACE "works.merisi.arpino.Cursor"
/* Each Arpino has a script file, and in KWin a script name, of its own. */
#define SCRIPT_PREFIX "arpino-cursor-"
#define PLUGIN_PREFIX "works.merisi.arpino.cursor-"
#define UNIQUE 6
/* KWin gives up on an unanswered call after 25 seconds. */
#define KEEP_ALIVE_USEC 10000000ull

static int answer_waiting(ArpinoCursorLink *link, int number) {
    if (!link->waiting) return -ENOENT;
    int r = sd_bus_reply_method_return(link->waiting, "i", number);
    link->waiting = sd_bus_message_unref(link->waiting);
    link->asked = number;
    link->since = arpino_now() / 1000;
    return r < 0 ? r : 0;
}

static int on_report(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    ArpinoCursorLink *link = data;
    int cursor = sd_bus_message_is_method_call(m, CURSOR_INTERFACE, "Report");
    int window = sd_bus_message_is_method_call(m, CURSOR_INTERFACE, "Window");
    int changed = sd_bus_message_is_method_call(m, CURSOR_INTERFACE, "Changed");
    int front = sd_bus_message_is_method_call(m, CURSOR_INTERFACE, "FrontApp");
    if (!cursor && !window && !changed && !front) return 0;
    const char *sender = sd_bus_message_get_sender(m);
    const char *frame = NULL;
    int number, x = 0, y = 0;
    if (!link->running || !sender || strcmp(sender, link->kwin)
        || sd_bus_message_read(m, "i", &number) <= 0 || number < 0)
        return sd_bus_reply_method_errorf(m, SD_BUS_ERROR_ACCESS_DENIED, "Not for you");
    if (changed) {
        if (number) link->window(link->context, number, NULL);
        return sd_bus_reply_method_return(m, "");
    }
    if (front) {
        link->frontApp(link->context, number);
        return sd_bus_reply_method_return(m, "");
    }
    if (link->waiting || (cursor && (number != link->asked || sd_bus_message_read(m, "ii", &x, &y) <= 0))
        || (window && (!number || -number != link->asked || sd_bus_message_read(m, "s", &frame) <= 0
                       || strlen(frame) > 256)))
        return sd_bus_reply_method_errorf(m, SD_BUS_ERROR_INVALID_ARGS, "Unexpected answer");
    sd_bus_message_unref(link->waiting);
    link->waiting = sd_bus_message_ref(m);
    link->since = arpino_now() / 1000;
    if (window) link->window(link->context, number, frame);
    else if (number > 0) link->handler(link->context, number, x, y);
    return 1;
}

/* No answer is waited for. */
static int unload(ArpinoCursorLink *link, const char *plugin) {
    return sd_bus_call_method_async(link->bus, NULL, "org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting",
                                    "unloadScript", NULL, NULL, "s", plugin);
}

/* KWin ended, or started again. Either way without the script. */
static int on_kwin_owner(sd_bus_message *m, void *data, sd_bus_error *e) {
    (void)e;
    ArpinoCursorLink *link = data;
    const char *name, *old, *new;
    if (sd_bus_message_read(m, "sss", &name, &old, &new) < 0) return 0;
    snprintf(link->kwin, sizeof link->kwin, "%s", new);
    link->waiting = sd_bus_message_unref(link->waiting);
    link->asked = 0;
    link->running = 0;
    return 0;
}

/* The directory entry can have changed since we opened it. Only use the
   original single-link file, never a symlink or a new owner of its name. */
static int same_script(int base, const char *name, int file) {
    struct stat opened, current;
    return file >= 0 && fstat(file, &opened) == 0 && S_ISREG(opened.st_mode)
        && opened.st_uid == getuid() && opened.st_nlink == 1
        && fstatat(base, name, &current, AT_SYMLINK_NOFOLLOW) == 0
        && current.st_dev == opened.st_dev && current.st_ino == opened.st_ino;
}

/* Scripts a killed Arpino left behind. One whose file is locked is in use. */
static void remove_stale_scripts(ArpinoCursorLink *link, const char *folder) {
    DIR *directory = opendir(folder);
    if (!directory) return;
    int base = dirfd(directory);
    if (base < 0) { closedir(directory); return; }
    const size_t start = strlen(SCRIPT_PREFIX);
    for (struct dirent *entry; (entry = readdir(directory));) {
        const char *name = entry->d_name;
        if (strncmp(name, SCRIPT_PREFIX, start) || strlen(name) != start + UNIQUE + 3
            || strspn(name + start, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789") != UNIQUE
            || strcmp(name + start + UNIQUE, ".js"))
            continue;
        int file = openat(base, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        if (file < 0) continue;
        if (flock(file, LOCK_EX | LOCK_NB) == 0 && same_script(base, name, file)) {
            char plugin[sizeof link->plugin];
            snprintf(plugin, sizeof plugin, PLUGIN_PREFIX "%.*s", UNIQUE, name + start);
            unlinkat(base, name, 0);
            unload(link, plugin);
        }
        close(file);
    }
    closedir(directory);
}

/* A new file under a name nobody could know, readable by this person only.
   Another Arpino may look for stale ones between making and locking it. */
static int make_script(ArpinoCursorLink *link, const char *folder) {
    for (int attempt = 0; attempt < 5; attempt++) {
        if (snprintf(link->script, sizeof link->script, "%s/" SCRIPT_PREFIX "XXXXXX.js", folder)
            >= (int)sizeof link->script) {
            link->script[0] = 0;
            return -ENAMETOOLONG;
        }
        link->file = mkostemps(link->script, 3, O_CLOEXEC);
        if (link->file < 0) { link->script[0] = 0; return -errno; }
        if (flock(link->file, LOCK_EX | LOCK_NB) == 0 && same_script(AT_FDCWD, link->script, link->file)) {
            snprintf(link->plugin, sizeof link->plugin, PLUGIN_PREFIX "%.*s", UNIQUE,
                     link->script + strlen(link->script) - UNIQUE - 3);
            return 0;
        }
        if (same_script(AT_FDCWD, link->script, link->file)) unlink(link->script);
        close(link->file);
        link->file = -1;
        link->script[0] = 0;
    }
    return -EBUSY;
}

int arpino_cursor_open(ArpinoCursorLink **out, ArpinoCursorHandler handler,
                       ArpinoWindowHandler window, ArpinoFrontAppHandler frontApp,
                       const char *script, void *context, char *reason, size_t size) {
    ArpinoCursorLink *link = calloc(1, sizeof *link);
    if (!link) return -ENOMEM;
    link->handler = handler;
    link->window = window;
    link->frontApp = frontApp;
    link->context = context;
    link->file = -1;
    const char *step = "the session bus is not reachable", *own = NULL, *runtime = getenv("XDG_RUNTIME_DIR");
    int r = sd_bus_open_user(&link->bus);
    if (r < 0) goto failed;
    sd_bus_set_method_call_timeout(link->bus, CALL_USEC);
    r = sd_bus_get_unique_name(link->bus, &own);
    if (r < 0) goto failed;
    step = "KWin is not running";
    r = sd_bus_add_match(link->bus, NULL,
                         "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',"
                         "arg0='org.kde.KWin'", on_kwin_owner, link);
    if (r < 0) goto failed;
    sd_bus_creds *creds = NULL;
    r = sd_bus_get_name_creds(link->bus, "org.kde.KWin", SD_BUS_CREDS_UNIQUE_NAME, &creds);
    const char *kwin = NULL;
    if (r >= 0) r = sd_bus_creds_get_unique_name(creds, &kwin);
    if (r >= 0) snprintf(link->kwin, sizeof link->kwin, "%s", kwin);
    sd_bus_creds_unref(creds);
    if (r < 0) goto failed;
    r = sd_bus_add_object(link->bus, NULL, CURSOR_PATH, on_report, link);
    if (r < 0) goto failed;

    step = "the cursor script cannot be written";
    if (!runtime || runtime[0] != '/') { r = -ENOENT; goto failed; }
    remove_stale_scripts(link, runtime);
    r = make_script(link, runtime);
    if (r < 0) goto failed;
    /* One call is out at a time. Arpino holds it until it wants to know the
       position; the answer to it is the number of the question, and only then
       is the position read and sent with that number. While nobody asks, the
       script does nothing, and if Arpino is gone it falls silent for good. */
    int wrote = dprintf(link->file,
        "const ownPID = %d;\n"
        "function report(number) {\n"
        "    const p = workspace.cursorPos;\n"
        "    callDBus('%s', '" CURSOR_PATH "', '" CURSOR_INTERFACE "', 'Report', number, p.x, p.y, next);\n"
        "}\n"
        "function windowAnswer(serial, frame) {\n"
        "    callDBus('%s', '" CURSOR_PATH "', '" CURSOR_INTERFACE "', 'Window', serial, frame, next);\n"
        "}\n"
        "function changed(id) {\n"
        "    callDBus('%s', '" CURSOR_PATH "', '" CURSOR_INTERFACE "', 'Changed', id);\n"
        "}\n"
        "function frontApp(target) {\n"
        "    callDBus('%s', '" CURSOR_PATH "', '" CURSOR_INTERFACE "', 'FrontApp', target);\n"
        "}\n"
        "%s\n", (int)getpid(), own, own, own, own, script);
    if (wrote < 0) { r = -EIO; goto failed; }
    *out = link;
    return 0;
failed:
    snprintf(reason, size, "%s (%s)", step, strerror(-r));
    arpino_cursor_close(link);
    return r;
}

void arpino_cursor_close(ArpinoCursorLink *link) {
    arpino_cursor_stop(link);
    if (same_script(AT_FDCWD, link->script, link->file)) unlink(link->script);
    if (link->file >= 0) close(link->file);
    sd_bus_flush_close_unref(link->bus);
    free(link);
}

#define LOAD_USEC 500000ull

static int load(ArpinoCursorLink *link, int *id) {
    if (!same_script(AT_FDCWD, link->script, link->file)) return -ESTALE;
    sd_bus_message *call = NULL, *reply = NULL;
    int r = sd_bus_message_new_method_call(link->bus, &call, "org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting",
                                           "loadScript");
    if (r >= 0) r = sd_bus_message_append(call, "ss", link->script, link->plugin);
    if (r >= 0) r = sd_bus_call(link->bus, call, LOAD_USEC, NULL, &reply);
    if (r >= 0) r = sd_bus_message_read(reply, "i", id);
    sd_bus_message_unref(call);
    sd_bus_message_unref(reply);
    return r;
}

int arpino_cursor_start(ArpinoCursorLink *link) {
    if (link->running) return 0;
    if (!link->kwin[0]) return -ENOTCONN;
    int id = -1;
    int r = load(link, &id);
    if (r >= 0 && id < 0) { /* one by this name is loaded already */
        unload(link, link->plugin);
        r = load(link, &id);
    }
    if (r < 0) return r;
    if (id < 0) return -EIO;
    link->running = 1;
    link->since = arpino_now() / 1000;
    char path[64];
    snprintf(path, sizeof path, "/Scripting/Script%d", id);
    r = sd_bus_call_method_async(link->bus, NULL, "org.kde.KWin", path, "org.kde.kwin.Script", "run",
                                 NULL, NULL, "");
    if (r < 0) arpino_cursor_stop(link);
    return r < 0 ? r : 0;
}

int arpino_cursor_stop(ArpinoCursorLink *link) {
    if (!link->running) return 0;
    link->running = 0;
    int r = unload(link, link->plugin);
    answer_waiting(link, 0); /* nobody hears it; the call is not left open */
    link->asked = 0;
    return r;
}

int arpino_cursor_is_running(ArpinoCursorLink *link) { return link->running; }
uint64_t arpino_cursor_owes_since(ArpinoCursorLink *link) {
    return link->running && !link->waiting ? link->since : 0;
}
int arpino_cursor_can_ask(ArpinoCursorLink *link) { return link->running && link->waiting; }
int arpino_cursor_ask(ArpinoCursorLink *link, int number) { return answer_waiting(link, number); }

int arpino_cursor_ask_window(ArpinoCursorLink *link, int number, const char *command) {
    if (!link->waiting || number <= 0) return -EINVAL;
    int r = sd_bus_reply_method_return(link->waiting, "s", command);
    link->waiting = sd_bus_message_unref(link->waiting);
    link->asked = -number;
    link->since = arpino_now() / 1000;
    return r < 0 ? r : 0;
}

int arpino_cursor_poll_info(ArpinoCursorLink *link, int *fd, int *events, uint64_t *timeout) {
    *timeout = link->waiting ? link->since + KEEP_ALIVE_USEC : UINT64_MAX;
    return poll_info(link->bus, fd, events, timeout);
}

int arpino_cursor_process(ArpinoCursorLink *link) {
    int r;
    while ((r = sd_bus_process(link->bus, NULL)) > 0) {}
    if (r >= 0 && link->waiting && arpino_now() / 1000 >= link->since + KEEP_ALIVE_USEC)
        r = answer_waiting(link, 0);
    return r;
}

/* ---- Arpino's own devices, seen from KWin ------------------------------- */

static int read_id(const char *event, const char *what, uint32_t *value) {
    char path[128];
    snprintf(path, sizeof path, "/sys/class/input/%s/device/id/%s", event, what);
    FILE *file = fopen(path, "re");
    if (!file) return -errno;
    int found = fscanf(file, "%x", value);
    fclose(file);
    return found == 1 ? 0 : -EIO;
}

/* One question to KWin, within what is left of the time. Whoever answers has
   to be the one who answered before; `owner` is empty at the first. */
static int ask_kwin(sd_bus *bus, const char *event, const char *name, char type, uint64_t end, char owner[64],
                    uint32_t *value) {
    char path[96];
    const char signature[] = {type, 0};
    const uint64_t now = arpino_now() / 1000;
    if (now >= end) return -ETIMEDOUT;
    snprintf(path, sizeof path, "/org/kde/KWin/InputDevice/%s", event);
    sd_bus_message *call = NULL, *reply = NULL;
    int r = sd_bus_message_new_method_call(bus, &call, "org.kde.KWin", path, "org.freedesktop.DBus.Properties", "Get");
    if (r >= 0) r = sd_bus_message_append(call, "ss", "org.kde.KWin.InputDevice", name);
    if (r >= 0) r = sd_bus_call(bus, call, end - now, NULL, &reply);
    if (r >= 0) r = sd_bus_message_read(reply, "v", signature, value);
    const char *sender = r >= 0 ? sd_bus_message_get_sender(reply) : NULL;
    if (r >= 0 && !sender) r = -EPROTO;
    if (r >= 0 && !*owner) snprintf(owner, 64, "%s", sender);
    if (r >= 0 && strcmp(owner, sender)) r = -ESTALE;
    sd_bus_message_unref(call);
    sd_bus_message_unref(reply);
    return r < 0 ? r : 0;
}

/* 1 when KWin has these very devices open and enabled, 0 when not (yet). */
static int are_opened(sd_bus *bus, const char *const *events, int count, uint64_t end, char owner[64]) {
    static const struct { const char *name; char type; } asked[] = {{"vendor", 'u'}, {"product", 'u'}, {"enabled", 'b'}};
    for (int i = 0; i < count; i++) {
        uint32_t want[3] = {0, 0, 1}, value;
        int r = read_id(events[i], "vendor", &want[0]);
        if (r >= 0) r = read_id(events[i], "product", &want[1]);
        if (r < 0) return r; /* it is gone */
        for (int what = 0; what < 3; what++) {
            value = UINT32_MAX;
            if (ask_kwin(bus, events[i], asked[what].name, asked[what].type, end, owner, &value) < 0
                || value != want[what])
                return 0;
        }
    }
    return 1;
}

/* sd-bus itself would wait for as long as the bus takes to say hello. */
static int is_connected(sd_bus *bus, uint64_t end) {
    int r;
    while ((r = sd_bus_is_ready(bus)) == 0) {
        r = sd_bus_process(bus, NULL);
        const uint64_t now = arpino_now() / 1000;
        if (r == 0 && now >= end) r = -ETIMEDOUT;
        if (r == 0) r = sd_bus_wait(bus, end - now);
        if (r < 0 && r != -EINTR) return r;
    }
    return r;
}

int arpino_kwin_has_opened(const char *const *nodes, int count, uint64_t usec) {
    const uint64_t end = arpino_now() / 1000 + usec;
    const char *events[8];
    if (count < 1 || count > 8) return -EINVAL;
    for (int i = 0; i < count; i++) {
        events[i] = strrchr(nodes[i], '/');
        if (!events[i]++) return -EINVAL;
    }
    sd_bus *bus = NULL;
    int r = sd_bus_open_user(&bus);
    if (r >= 0) r = is_connected(bus, end);
    /* The answers come one after the other, and what was true at the first may
       not be at the last. So all of them have to be good twice in a row, from
       the same KWin: then there was a moment at which all of it held. */
    int good = 0;
    char owner[64] = "";
    while (r >= 0 && good < 2) {
        if (!good) *owner = 0;
        r = are_opened(bus, events, count, end, owner);
        good = r > 0 ? good + 1 : 0;
        if (good == 2 || r < 0) break;
        if (arpino_now() / 1000 >= end) r = -ETIMEDOUT;
        else if (!good) usleep(3000);
    }
    sd_bus_close_unref(bus);
    return r < 0 ? r : 0;
}

/* ---- Notification ------------------------------------------------------- */

int arpino_notify(const char *title, const char *text) {
    sd_bus *bus = NULL;
    int result = sd_bus_open_user(&bus);
    if (result >= 0) {
        sd_bus_set_method_call_timeout(bus, 2000000);
        result = sd_bus_call_method(bus, "org.freedesktop.Notifications", "/org/freedesktop/Notifications",
                                    "org.freedesktop.Notifications", "Notify", NULL, NULL, "susssasa{sv}i",
                                    "Arpino", 0u, "works.merisi.arpino", title, text, 0, 0, -1);
    }
    sd_bus_flush_close_unref(bus);
    return result < 0 ? result : 0;
}
