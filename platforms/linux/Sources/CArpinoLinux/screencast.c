#include "PortalPeer.h"
#include "Portal.h"
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>

/* A monitor, chosen explicitly once per session. No restore token, cursor,
   window source, system-wide remote or implicit permission. The input loop
   never waits for the portal, its chooser or a PipeWire frame. */
#define SCREENCAST "org.freedesktop.portal.ScreenCast"
enum Stage { REGISTER, CREATE, SELECT_SOURCE, START, REMOTE, VIDEO };
struct PortalShare {
    sd_bus *bus;
    char owner[256], session[384], request[384];
    enum Stage stage;
    int error, acknowledged;
    uint64_t deadline;
    sd_bus_message *early;
    uint32_t node;
    uint64_t serial;
    ArpinoCastSource source;
    int remote;
};

void share_close(PortalShare *p) {
    if (!p) return;
    if (p->remote >= 0) close(p->remote);
    if (p->stage > CREATE) {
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

static int next(PortalShare *p);

static int read_stream(PortalShare *p, sd_bus_message *m) {
    if (!find_field(m, "streams", "a(ua{sv})")
        || sd_bus_message_enter_container(m, 'a', "(ua{sv})") <= 0
        || sd_bus_message_enter_container(m, 'r', "ua{sv}") <= 0
        || sd_bus_message_read(m, "u", &p->node) <= 0 || p->node == UINT32_MAX
        || sd_bus_message_enter_container(m, 'a', "{sv}") <= 0) return -EIO;
    uint32_t type = 0;
    ArpinoCastSource *s = &p->source;
    while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
        const char *key;
        if (sd_bus_message_read(m, "s", &key) <= 0) return -EIO;
        if (!strcmp(key, "source_type")) {
            if (sd_bus_message_read(m, "v", "u", &type) <= 0) return -EIO;
        } else if (!strcmp(key, "position")) {
            if (sd_bus_message_read(m, "v", "(ii)", &s->x, &s->y) <= 0) return -EIO;
            s->hasPosition = 1;
        } else if (!strcmp(key, "size")) {
            if (sd_bus_message_read(m, "v", "(ii)", &s->width, &s->height) <= 0 ||
                s->width <= 0 || s->height <= 0) return -EIO;
            s->hasSize = 1;
        } else if (!strcmp(key, "pipewire-serial")) {
            if (sd_bus_message_read(m, "v", "t", &p->serial) <= 0) return -EIO;
        } else if (sd_bus_message_skip(m, "v") < 0) return -EIO;
        if (sd_bus_message_exit_container(m) < 0) return -EIO;
    }
    if (type != 1 || sd_bus_message_exit_container(m) < 0 || sd_bus_message_exit_container(m) < 0
        || sd_bus_message_at_end(m, 0) <= 0) return -ENOTSUP;
    return 0;
}

static int response(PortalShare *p, sd_bus_message *m) {
    uint32_t result;
    p->request[0] = 0;
    if (sd_bus_message_read(m, "u", &result) <= 0) return -EIO;
    if (result) return result == 1 ? -ECANCELED : -EIO;
    if (p->stage == CREATE) {
        const char *path;
        if (!find_field(m, "session_handle", "s") || sd_bus_message_read(m, "s", &path) <= 0
            || strcmp(path, p->session)) return -EIO;
    } else if (p->stage == START) {
        int r = read_stream(p, m);
        if (r < 0) return r;
    } else if (p->stage != SELECT_SOURCE) return -EIO;
    return next(p);
}

static int reply(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)error;
    PortalShare *p = data;
    const char *sender = sd_bus_message_get_sender(m);
    if (p->error) return 0;
    if (sd_bus_message_is_method_error(m, NULL) || !sender || sender[0] != ':' || strlen(sender) >= sizeof p->owner
        || (p->owner[0] && strcmp(sender, p->owner))) {
        p->error = -EIO;
    } else if (p->stage == REGISTER) {
        strcpy(p->owner, sender);
        // The portal has finished identifying this peer through /proc.
        // Restrict access before requesting the PipeWire descriptor.
        p->error = arpino_forbid_dumps();
        if (!p->error) p->error = next(p);
    } else if (p->stage == REMOTE) {
        int fd = -1;
        if (sd_bus_message_read(m, "h", &fd) <= 0 || (p->remote = fcntl(fd, F_DUPFD_CLOEXEC, 3)) < 0) {
            p->error = -EIO;
        } else {
            p->deadline = UINT64_MAX;
            p->stage = VIDEO;
        }
    } else {
        const char *path;
        if (sd_bus_message_read(m, "o", &path) <= 0 || strcmp(path, p->request)) p->error = -EIO;
        else if (p->early) {
            sd_bus_message *early = p->early;
            p->early = NULL;
            sd_bus_message_rewind(early, 1);
            p->error = response(p, early);
            sd_bus_message_unref(early);
        } else p->acknowledged = 1;
    }
    return 0;
}

static int next(PortalShare *p) {
    char sender[256], token[48];
    p->acknowledged = 0;
    p->deadline = arpino_now() / 1000 + 10000000;
    if (++p->stage != REMOTE && portal_token(p->bus, sender, token, p->request) < 0) return -EIO;
    int r;
    switch (p->stage) {
    case CREATE:
        snprintf(p->session, sizeof p->session, DESKTOP "/session/%s/%s", sender, token);
        r = sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, SCREENCAST, "CreateSession",
            reply, p, "a{sv}", 2, "handle_token", "s", token, "session_handle_token", "s", token);
        break;
    case SELECT_SOURCE:
        r = sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, SCREENCAST, "SelectSources",
            reply, p, "oa{sv}", p->session, 4, "handle_token", "s", token, "types", "u", 1u,
            "multiple", "b", 0, "cursor_mode", "u", 1u);
        break;
    case START:
        p->deadline = UINT64_MAX;
        r = sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, SCREENCAST, "Start",
            reply, p, "osa{sv}", p->session, "", 1, "handle_token", "s", token);
        break;
    case REMOTE:
        r = sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, SCREENCAST, "OpenPipeWireRemote",
            reply, p, "oa{sv}", p->session, 0);
        break;
    default: return -EIO;
    }
    return r < 0 ? r : 0;
}

static int signal_received(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)error;
    PortalShare *p = data;
    const char *sender = sd_bus_message_get_sender(m), *path = sd_bus_message_get_path(m);
    if (p->error || !sender || !path || !p->owner[0]) return 0;
    if (sd_bus_message_is_signal(m, "org.freedesktop.DBus", "NameOwnerChanged")
        && !strcmp(sender, "org.freedesktop.DBus")) {
        const char *name, *before, *after;
        if (sd_bus_message_read(m, "sss", &name, &before, &after) > 0 &&
            !strcmp(name, PORTAL) && !strcmp(p->owner, before)) p->error = -ENOTCONN;
    } else if (!strcmp(sender, p->owner)) {
        if (sd_bus_message_is_signal(m, SESSION, "Closed") && !strcmp(path, p->session))
            p->error = -ECANCELED;
        if (sd_bus_message_is_signal(m, REQUEST, "Response") && !strcmp(path, p->request)) {
            if (p->acknowledged) p->error = response(p, m);
            else if (!p->early) p->early = sd_bus_message_ref(m);
        }
    }
    return 0;
}

PortalShare *share_open(void) {
    PortalShare *p = calloc(1, sizeof *p);
    if (!p) return NULL;
    p->remote = -1;
    if (sd_bus_open_user(&p->bus) < 0 || sd_bus_set_method_call_timeout(p->bus, 5000000) < 0
        || sd_bus_add_match_async(p->bus, NULL, "type='signal',sender='" PORTAL "',path_namespace='" DESKTOP "'",
                                 signal_received, NULL, p) < 0
        || sd_bus_add_match_async(p->bus, NULL, "type='signal',sender='org.freedesktop.DBus',"
            "interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='" PORTAL "'",
            signal_received, NULL, p) < 0
        || sd_bus_call_method_async(p->bus, NULL, PORTAL, DESKTOP, REGISTRY, "Register",
                                    reply, p, "sa{sv}", APP_ID, 0) < 0) {
        share_close(p);
        return NULL;
    }
    p->deadline = arpino_now() / 1000 + 10000000;
    return p;
}

int share_poll_info(PortalShare *p, int *fd, int *events, uint64_t *deadline) {
    *fd = sd_bus_get_fd(p->bus);
    *events = sd_bus_get_events(p->bus);
    if (*fd < 0 || *events < 0 || sd_bus_get_timeout(p->bus, deadline) < 0)
        return p->error = -EIO;
    if (p->deadline < *deadline) *deadline = p->deadline;
    return 0;
}

int share_process(PortalShare *p, ArpinoCastSource *source, int *remote, uint32_t *node, uint64_t *serial) {
    int r;
    while ((r = sd_bus_process(p->bus, NULL)) > 0 && !p->error) {}
    if (r < 0 || p->error < 0) return r < 0 ? r : p->error;
    if (p->remote >= 0) {
        *source = p->source;
        *node = p->node;
        *serial = p->serial;
        *remote = p->remote;
        p->remote = -1;
        return 1;
    }
    return arpino_now() / 1000 >= p->deadline ? -ETIMEDOUT : 0;
}
