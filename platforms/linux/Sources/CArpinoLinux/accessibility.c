/* Read-only AT-SPI. No global cache, application names, Text, Value, or
   Action calls. Quick Mode can also request a verified button's Name. */
#include "arpino_linux.h"

#include <atspi/atspi-constants.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>

struct ArpinoAccessibleApp {
    sd_bus *bus;
    uint64_t deadline;
    int gecko;
    char owner[256];  /* unique bus name for this connection's lifetime */
};

/* One deadline for the whole operation. A hung application cannot keep a
   discovery worker busy for the usual D-Bus timeout on every node. */
static int budget(sd_bus *bus, uint64_t deadline) {
    uint64_t now = arpino_now();
    if (now >= deadline) return 0;
    uint64_t usec = (deadline - now) / 1000 + 1;
    return sd_bus_set_method_call_timeout(bus, usec < 50000 ? usec : 50000) >= 0;
}

int arpino_accessibility_enabled(void) {
    sd_bus *user = NULL;
    int enabled = 0;
    int r = sd_bus_open_user(&user);
    if (r >= 0) r = sd_bus_set_method_call_timeout(user, 250000);
    if (r >= 0) r = sd_bus_get_property_trivial(user, "org.a11y.Bus", "/org/a11y/bus",
                                                "org.a11y.Status", "IsEnabled", NULL, 'b', &enabled);
    sd_bus_close_unref(user);
    return r < 0 ? r : enabled != 0;
}

static sd_bus *accessibility_bus(uint64_t deadline) {
    sd_bus *user = NULL, *bus = NULL;
    sd_bus_message *answer = NULL;
    const char *address;
    if (sd_bus_open_user(&user) >= 0 && budget(user, deadline)
        && sd_bus_call_method(user, "org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus",
                              "GetAddress", NULL, &answer, "") >= 0
        && sd_bus_message_read(answer, "s", &address) > 0 && !strncmp(address, "unix:", 5)
        && !strchr(address, ';') && sd_bus_new(&bus) >= 0) {
        if (sd_bus_set_address(bus, address) < 0 || sd_bus_set_bus_client(bus, 1) < 0
            || !budget(bus, deadline) || sd_bus_start(bus) < 0)
            bus = sd_bus_close_unref(bus);
    }
    sd_bus_message_unref(answer);
    sd_bus_close_unref(user);
    return bus;
}

/* Check process ownership on the accessibility bus itself. Never match
   applications by visible names, focus guesses or approximate window size. */
static int find_owner(ArpinoAccessibleApp *app, int32_t pid) {
    sd_bus_message *children = NULL;
    if (!budget(app->bus, app->deadline)) return 0;
    int r = sd_bus_call_method(app->bus, ATSPI_DBUS_NAME_REGISTRY, ATSPI_DBUS_PATH_ROOT,
                               ATSPI_DBUS_INTERFACE_ACCESSIBLE, "GetChildren", NULL, &children, "");
    if (r >= 0) r = sd_bus_message_enter_container(children, 'a', "(so)");
    const char *name, *path;
    int count = 0;
    while (r > 0 && (r = sd_bus_message_read(children, "(so)", &name, &path)) > 0) {
        if (++count > 256 || !budget(app->bus, app->deadline)) { r = -ETIMEDOUT; break; }
        if (name[0] != ':' || strlen(name) >= sizeof app->owner || strcmp(path, ATSPI_DBUS_PATH_ROOT)) continue;
        sd_bus_creds *creds = NULL;
        pid_t actual = 0;
        if (sd_bus_get_name_creds(app->bus, name, SD_BUS_CREDS_PID, &creds) >= 0)
            sd_bus_creds_get_pid(creds, &actual);
        sd_bus_creds_unref(creds);
        if (actual != pid) continue;
        if (app->owner[0]) { r = -EINVAL; break; }
        memcpy(app->owner, name, strlen(name) + 1);
    }
    sd_bus_message_unref(children);
    return r == 0 && app->owner[0];
}

ArpinoAccessibleApp *arpino_accessible_open(int32_t pid, uint64_t deadline) {
    if (pid <= 0) return NULL;
    ArpinoAccessibleApp *app = calloc(1, sizeof *app);
    if (!app) return NULL;
    app->deadline = deadline;
    app->bus = accessibility_bus(deadline);
    if (app->bus && find_owner(app, pid) && budget(app->bus, deadline)) {
        /* Ask the verified owner for its toolkit, never its app or window name.
           Toolkit conventions do not establish window identity. */
        char *toolkit = NULL;
        if (sd_bus_get_property_string(app->bus, app->owner, ATSPI_DBUS_PATH_ROOT,
                                       ATSPI_DBUS_INTERFACE_APPLICATION, "ToolkitName", NULL, &toolkit) >= 0)
            app->gecko = !strcmp(toolkit, "Gecko");
        free(toolkit);
        return app;
    }
    arpino_accessible_close(app);
    return NULL;
}

int arpino_accessible_is_gecko(const ArpinoAccessibleApp *app) { return app->gecko; }

void arpino_accessible_close(ArpinoAccessibleApp *app) {
    if (!app) return;
    sd_bus_close_unref(app->bus);
    free(app);
}

void arpino_accessible_deadline(ArpinoAccessibleApp *app, uint64_t deadline) {
    app->deadline = deadline;
}

int arpino_accessible_children(ArpinoAccessibleApp *app, const char *path, int limit,
                               ArpinoAccessibleChild child, void *context) {
    if (!budget(app->bus, app->deadline)) return -ETIMEDOUT;
    sd_bus_message *children = NULL;
    int r = sd_bus_call_method(app->bus, app->owner, path ? path : ATSPI_DBUS_PATH_ROOT,
                               ATSPI_DBUS_INTERFACE_ACCESSIBLE, "GetChildren", NULL, &children, "");
    if (r >= 0) r = sd_bus_message_enter_container(children, 'a', "(so)");
    int count = 0;
    const char *name, *node;
    while (r > 0 && (r = sd_bus_message_read(children, "(so)", &name, &node)) > 0) {
        if (++count > limit) { r = -E2BIG; break; }
        if (strcmp(name, app->owner) || !strcmp(node, ATSPI_DBUS_PATH_NULL) || strlen(node) > 1024) {
            r = -EINVAL;
            break;
        }
        child(context, node);
    }
    sd_bus_message_unref(children);
    return r < 0 ? r : count;
}

/* Gecko fetches geometry and hit information from a content process on
   demand. Its first reply may be null. Wait for the document's own extents
   before visiting its children, on the discovery worker's original budget.
   This query never counts as a hit on a control. */
static int gecko_document(ArpinoAccessibleApp *app, const char *path) {
    if (!budget(app->bus, app->deadline)) return -ETIMEDOUT;
    sd_bus_call_method(app->bus, app->owner, path, ATSPI_DBUS_INTERFACE_COMPONENT,
                       "GetAccessibleAtPoint", NULL, NULL, "iiu", 0, 0, (uint32_t)ATSPI_COORD_TYPE_WINDOW);
    for (uint64_t wait = 1000000;; wait *= 2) {
        int32_t bounds[4];
        if (arpino_accessible_bounds(app, path, bounds) < 0) return -EIO;
        if (bounds[2] > 0 && bounds[3] > 0) return 0;
        uint64_t now = arpino_now();
        if (wait > 16000000 || now >= app->deadline || wait >= app->deadline - now) return -ETIMEDOUT;
        arpino_poll(NULL, 0, wait);
    }
}

int arpino_accessible_facts(ArpinoAccessibleApp *app, const char *path, uint32_t *role, uint64_t *states) {
    if (!budget(app->bus, app->deadline)) return -ETIMEDOUT;
    sd_bus_message *reply = NULL;
    int r = sd_bus_call_method(app->bus, app->owner, path, ATSPI_DBUS_INTERFACE_ACCESSIBLE,
                               "GetRole", NULL, &reply, "");
    if (r >= 0) r = sd_bus_message_read(reply, "u", role);
    reply = sd_bus_message_unref(reply);
    if (r <= 0 || !budget(app->bus, app->deadline)) return -EIO;
    r = sd_bus_call_method(app->bus, app->owner, path, ATSPI_DBUS_INTERFACE_ACCESSIBLE,
                           "GetState", NULL, &reply, "");
    uint32_t low, high;
    if (r >= 0) r = sd_bus_message_enter_container(reply, 'a', "u");
    if (r > 0) r = sd_bus_message_read(reply, "uu", &low, &high);
    if (r > 0) *states = ((uint64_t)high << 32) | low;
    sd_bus_message_unref(reply);
    if (r <= 0) return -EIO;
    if (app->gecko && *role == ATSPI_ROLE_DOCUMENT_WEB && (*states & (1ULL << ATSPI_STATE_VISIBLE))
        && !(*states & (1ULL << ATSPI_STATE_DEFUNCT))) return gecko_document(app, path);
    return 0;
}

/* Keep the property request next to a fresh native role and state check.
   A recycled path must not turn a button request into a field-name read. */
int arpino_accessible_button_name(ArpinoAccessibleApp *app, const char *path, uint32_t expected,
                                  char *buffer, size_t capacity) {
    uint32_t role;
    uint64_t states;
    if (arpino_accessible_facts(app, path, &role, &states) < 0 || role != expected) return -ESTALE;
    switch (role) {
    case ATSPI_ROLE_BUTTON: case ATSPI_ROLE_TOGGLE_BUTTON: case ATSPI_ROLE_CHECK_BOX:
    case ATSPI_ROLE_SWITCH: case ATSPI_ROLE_RADIO_BUTTON: break;
    default: return -EPERM;
    }
    const uint64_t required = (1ULL << ATSPI_STATE_SENSITIVE) | (1ULL << ATSPI_STATE_VISIBLE);
    const uint64_t showing = (1ULL << ATSPI_STATE_SHOWING) | (app->gecko ? 1ULL << ATSPI_STATE_OPAQUE : 0);
    if ((states & required) != required || !(states & showing) ||
        (states & ((1ULL << ATSPI_STATE_EDITABLE) | (1ULL << ATSPI_STATE_DEFUNCT)))) return -EPERM;
    if (!budget(app->bus, app->deadline)) return -ETIMEDOUT;
    sd_bus_message *reply = NULL;
    int r = sd_bus_get_property(app->bus, app->owner, path, ATSPI_DBUS_INTERFACE_ACCESSIBLE,
                                "Name", NULL, &reply, "s");
    const char *name;
    if (r >= 0) r = sd_bus_message_read(reply, "s", &name);
    if (r > 0) {
        size_t length = strnlen(name, capacity);
        if (length == 0 || length >= capacity) r = 0;
        else { memcpy(buffer, name, length + 1); r = 1; }
    }
    sd_bus_message_unref(reply);
    return r;
}

int arpino_accessible_bounds(ArpinoAccessibleApp *app, const char *path, int32_t bounds[4]) {
    if (!budget(app->bus, app->deadline)) return -ETIMEDOUT;
    sd_bus_message *reply = NULL;
    int r = sd_bus_call_method(app->bus, app->owner, path, ATSPI_DBUS_INTERFACE_COMPONENT,
                               "GetExtents", NULL, &reply, "u", (uint32_t)ATSPI_COORD_TYPE_WINDOW);
    if (r >= 0) r = sd_bus_message_read(reply, "(iiii)", bounds, bounds + 1, bounds + 2, bounds + 3);
    sd_bus_message_unref(reply);
    return r > 0 ? 0 : -EIO;
}

/* A button can return its contained label. Follow only that hit's ancestry,
   checking the same application's unique name at every step. */
int arpino_accessible_hit(ArpinoAccessibleApp *app, const char *window, const char *control,
                          int32_t x, int32_t y, int selectable) {
    if (!budget(app->bus, app->deadline)) return -ETIMEDOUT;
    sd_bus_message *hit = NULL;
    int r = sd_bus_call_method(app->bus, app->owner, window, ATSPI_DBUS_INTERFACE_COMPONENT,
                               "GetAccessibleAtPoint", NULL, &hit, "iiu", x, y, (uint32_t)ATSPI_COORD_TYPE_WINDOW);
    int belongs = -EIO;
    for (int i = 0; r >= 0 && i < 8; i++) {
        const char *name, *node;
        if (sd_bus_message_read(hit, "(so)", &name, &node) <= 0 || strlen(node) > 1024) break;
        if (!strcmp(node, ATSPI_DBUS_PATH_NULL) || strcmp(name, app->owner) || !strcmp(node, window)) {
            belongs = 0;
            break;
        }
        if (!strcmp(node, control)) { belongs = 1; break; }
        if (selectable) {
            /* An embedded action must never be clicked as a row. Allow
               only the item itself or one direct, static label or image. */
            uint32_t role;
            uint64_t states;
            if (i > 0 || arpino_accessible_facts(app, node, &role, &states) < 0) break;
            if ((role != ATSPI_ROLE_LABEL && role != ATSPI_ROLE_IMAGE)
                || (states & ((1ULL << ATSPI_STATE_EDITABLE) | (1ULL << ATSPI_STATE_FOCUSABLE)))) {
                belongs = 0;
                break;
            }
        }
        // A different hit on a deep web page can be dozens of ancestors
        // from the frame. Reject this control at the ancestry limit. A
        // guided query still treats a mismatch as incomplete.
        if (app->gecko && i == 7) { belongs = 0; break; }
        if (!budget(app->bus, app->deadline)) break;
        sd_bus_message *parent = NULL;
        r = sd_bus_get_property(app->bus, app->owner, node, ATSPI_DBUS_INTERFACE_ACCESSIBLE,
                                "Parent", NULL, &parent, "(so)");
        sd_bus_message_unref(hit);
        hit = parent;
    }
    sd_bus_message_unref(hit);
    return belongs;
}
