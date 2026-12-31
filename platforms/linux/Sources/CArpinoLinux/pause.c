#include "PortalPeer.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>
#include "Portal.h"

/* A separate GlobalShortcuts session can resume Arpino even when all input
   devices are closed. No call waits for a portal backend or for user input.
   Closing this connection also drops any outstanding requests. */
#define SHORTCUTS "org.freedesktop.portal.GlobalShortcuts"
#define ACTION "arpino-pause"

struct PortalShortcut {
    sd_bus *bus;
    sd_bus_message *early;
    char owner[256], session[384], request[384], preferred[96], label[128];
    int created, acknowledged, down, pressed, error;
    uint64_t deadline;
};

void shortcut_close(PortalShortcut *p) {
    if (!p) return;
    if (p->created) {
        sd_bus_message *close = NULL;
        if (sd_bus_message_new_method_call(p->bus, &close, p->owner, p->session, SESSION, "Close") >= 0) {
            sd_bus_message_set_expect_reply(close, 0);
            sd_bus_send(p->bus, close, NULL);
        }
        sd_bus_message_unref(close);
    }
    sd_bus_message_unref(p->early);
    sd_bus_close_unref(p->bus);
    free(p);
}

static int read_binding(PortalShortcut *p, sd_bus_message *m) {
    if (sd_bus_message_enter_container(m, 'a', "(sa{sv})") <= 0) return 0;
    while (sd_bus_message_enter_container(m, 'r', "sa{sv}") > 0) {
        const char *id, *label;
        if (sd_bus_message_read(m, "s", &id) <= 0) return 0;
        if (!strcmp(id, ACTION)) {
            if (!find_field(m, "trigger_description", "s") || sd_bus_message_read(m, "s", &label) <= 0
                || !*label || strlen(label) >= sizeof p->label || strpbrk(label, "\r\n\t")) return 0;
            strcpy(p->label, label);
            p->deadline = UINT64_MAX;
            return 1;
        }
        if (sd_bus_message_skip(m, "a{sv}") < 0 || sd_bus_message_exit_container(m) < 0) return 0;
    }
    return 0;
}

static int request(PortalShortcut *p);

static int response(PortalShortcut *p, sd_bus_message *m) {
    const char *sender = sd_bus_message_get_sender(m);
    if (!sender || strcmp(p->owner, sender)) return 0;
    p->request[0] = 0;
    uint32_t status;
    if (sd_bus_message_read(m, "u", &status) <= 0) return -EIO;
    if (status) return status == 1 ? -ECANCELED : -EIO;
    if (!p->created) {
        const char *path;
        /* The portal specification encodes session_handle as a string. */
        if (!find_field(m, "session_handle", "s") || sd_bus_message_read(m, "s", &path) <= 0
            || strcmp(path, p->session)) return -EIO;
        p->created = 1;
        int result = request(p);
        return result < 0 ? result : 0;
    }
    if (!find_field(m, "shortcuts", "a(sa{sv})") || !read_binding(p, m)) return -ENOENT;
    return 0;
}

static int replied(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)error;
    PortalShortcut *p = data;
    const char *path, *sender = sd_bus_message_get_sender(m);
    if (p->error) return 0;
    if (sd_bus_message_is_method_error(m, NULL) || !sender || sender[0] != ':'
        || strlen(sender) >= sizeof p->owner || (p->owner[0] && strcmp(p->owner, sender))
        || sd_bus_message_read(m, "o", &path) <= 0 || strcmp(path, p->request)) {
        p->error = -EIO;
        return 0;
    }
    strcpy(p->owner, sender);
    p->acknowledged = 1;
    if (p->early) {
        sd_bus_message *early = p->early;
        p->early = NULL;
        sd_bus_message_rewind(early, 1);
        p->error = response(p, early);
        sd_bus_message_unref(early);
    }
    return 0;
}

static int request(PortalShortcut *p) {
    char sender[256], token[48];
    if (portal_token(p->bus, sender, token, p->request) < 0) return -EIO;
    p->acknowledged = 0;
    p->deadline = arpino_now() / 1000 + 10000000;
    if (!p->created) {
        snprintf(p->session, sizeof p->session, DESKTOP "/session/%s/%s", sender, token);
        return sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, SHORTCUTS, "CreateSession",
            replied, p, "a{sv}", 2, "handle_token", "s", token, "session_handle_token", "s", token);
    }
    if (!p->preferred[0]) {
        return sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, SHORTCUTS, "ListShortcuts",
            replied, p, "oa{sv}", p->session, 1, "handle_token", "s", token);
    }
    /* The user may take as long as needed in KDE's chooser or cancel in the tray. */
    p->deadline = UINT64_MAX;
    return sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, SHORTCUTS, "BindShortcuts",
        replied, p, "oa(sa{sv})sa{sv}", p->session, 1, ACTION, 2,
        "description", "s", "Pause or resume Arpino", "preferred_trigger", "s", p->preferred,
        "", 1, "handle_token", "s", token);
}

static int portal_signal(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)error;
    PortalShortcut *p = data;
    const char *path = sd_bus_message_get_path(m), *sender = sd_bus_message_get_sender(m);
    if (p->error || !path || !sender || (p->owner[0] && strcmp(p->owner, sender))) return 0;
    if (sd_bus_message_is_signal(m, REQUEST, "Response") && !strcmp(path, p->request)) {
        /* The Response can race its method reply. Check the unique sender of
           both before accepting even the first session or any subsequent key. */
        if (p->acknowledged) p->error = response(p, m);
        else if (!p->early) p->early = sd_bus_message_ref(m);
        return 0;
    }
    if (!p->created) return 0;
    if (sd_bus_message_is_signal(m, SESSION, "Closed") && !strcmp(path, p->session)) {
        p->error = -ENOTCONN;
        return 0;
    }
    const char *session, *action;
    if (!p->label[0] || strcmp(path, DESKTOP) || sd_bus_message_read(m, "o", &session) <= 0 ||
        strcmp(session, p->session)) return 0;
    if (sd_bus_message_is_signal(m, SHORTCUTS, "ShortcutsChanged")) {
        if (!read_binding(p, m)) p->error = -ENOENT;
    } else if (sd_bus_message_has_signature(m, "osta{sv}") && sd_bus_message_read(m, "s", &action) > 0
               && !strcmp(action, ACTION)) {
        if (sd_bus_message_is_signal(m, SHORTCUTS, "Activated") && !p->down) {
            p->down = 1;
            p->pressed = 1;
        }
        if (sd_bus_message_is_signal(m, SHORTCUTS, "Deactivated")) p->down = 0;
    }
    return 0;
}

static int owner_changed(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)error;
    PortalShortcut *p = data;
    const char *name, *before, *after;
    if (p->owner[0] && sd_bus_message_read(m, "sss", &name, &before, &after) > 0 &&
        !strcmp(name, PORTAL) && !strcmp(before, p->owner)) p->error = -ENOTCONN;
    return 0;
}

/* A launch from a shell may have no desktop identity. Establish ours before
   requesting a session, so KDE can find the same assignment next time. */
static int registered(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)error;
    PortalShortcut *p = data;
    const char *sender = sd_bus_message_get_sender(m);
    if (sd_bus_message_is_method_error(m, "org.freedesktop.portal.Error.Failed")) {
        p->error = -ENODEV; /* Unable to identify the desktop application. */
        return 0;
    }
    if (sd_bus_message_is_method_error(m, NULL) || !sender || sender[0] != ':' ||
        strlen(sender) >= sizeof p->owner) {
        p->error = -EIO;
        return 0;
    }
    strcpy(p->owner, sender);
    // Identification is the only call that needs /proc access to this peer.
    p->error = arpino_forbid_dumps();
    if (!p->error && request(p) < 0) p->error = -EIO;
    return 0;
}

PortalShortcut *shortcut_open(const char *preferred) {
    PortalShortcut *p = calloc(1, sizeof *p);
    if (!p) return NULL;
    if (preferred && (!*preferred || strlen(preferred) >= sizeof p->preferred)) goto fail;
    if (preferred) strcpy(p->preferred, preferred);
    if (sd_bus_open_user(&p->bus) < 0 || sd_bus_set_method_call_timeout(p->bus, 5000000) < 0
        || sd_bus_add_match_async(p->bus, NULL, "type='signal',sender='" PORTAL "',path_namespace='" DESKTOP "'",
                                 portal_signal, NULL, p) < 0
        || sd_bus_add_match_async(p->bus, NULL, "type='signal',sender='org.freedesktop.DBus',"
            "interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='" PORTAL "'",
            owner_changed, NULL, p) < 0
        || sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, REGISTRY, "Register",
                                    registered, p, "sa{sv}", APP_ID, 0) < 0) goto fail;
    p->deadline = arpino_now() / 1000 + 10000000;
    return p;
fail:
    shortcut_close(p);
    return NULL;
}

int shortcut_poll_info(PortalShortcut *p, int *fd, int *events, uint64_t *deadline) {
    *fd = sd_bus_get_fd(p->bus);
    *events = sd_bus_get_events(p->bus);
    if (*fd < 0 || *events < 0 || sd_bus_get_timeout(p->bus, deadline) < 0) {
        p->error = -EIO;
        return p->error;
    }
    if (p->deadline < *deadline) *deadline = p->deadline;
    return 0;
}

int shortcut_process(PortalShortcut *p, const char **description) {
    int r;
    while ((r = sd_bus_process(p->bus, NULL)) > 0 && !p->error) {}
    if (r < 0) return r;
    if (p->error < 0) return p->error;
    if (arpino_now() / 1000 >= p->deadline) return -ETIMEDOUT;
    *description = p->label;
    const int pressed = p->pressed;
    p->pressed = 0;
    return pressed;
}
