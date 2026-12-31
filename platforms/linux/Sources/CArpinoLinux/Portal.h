#ifndef ARPINO_PORTAL_H
#define ARPINO_PORTAL_H
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <systemd/sd-bus.h>
#include <systemd/sd-id128.h>

#define PORTAL "org.freedesktop.portal.Desktop"
#define DESKTOP "/org/freedesktop/portal/desktop"
#define REQUEST "org.freedesktop.portal.Request"
#define SESSION "org.freedesktop.portal.Session"
#define REGISTRY "org.freedesktop.host.portal.Registry"
#define APP_ID "works.merisi.arpino" /* installed-files.sh desktop entry */

/* Predict the request path before calling, so a fast portal response cannot
   get lost or be mistaken for an older request. */
static int portal_token(sd_bus *bus, char sender[256], char token[48], char path[384]) {
    sd_id128_t id;
    const char *name;
    if (sd_id128_randomize(&id) < 0 || sd_bus_get_unique_name(bus, &name) < 0 || name[0] != ':'
        || strlen(name) > 255) return -EIO;
    strcpy(sender, name + 1);
    for (char *s = sender; *s; ++s) if (*s == '.') *s = '_';
    snprintf(token, 48, "arpino_%s", SD_ID128_TO_STRING(id));
    snprintf(path, 384, DESKTOP "/request/%s/%s", sender, token);
    return 0;
}

/* Stop at the variant of one named field in an a{sv}. */
static int find_field(sd_bus_message *m, const char *field, const char *signature) {
    if (sd_bus_message_enter_container(m, 'a', "{sv}") <= 0) return 0;
    while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
        const char *key;
        if (sd_bus_message_read(m, "s", &key) <= 0) return 0;
        if (!strcmp(key, field)) return sd_bus_message_enter_container(m, 'v', signature) > 0;
        if (sd_bus_message_skip(m, "v") < 0 || sd_bus_message_exit_container(m) < 0) return 0;
    }
    return 0;
}

#endif
