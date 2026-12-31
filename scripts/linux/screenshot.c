/* Saves what a nested KWin shows as a PNG: screenshot <file.png> [output]
   The active screen, not the workspace: at 1.45 the workspace call rounds to
   2161 rows and blurs horizontal lines that are sharp on the screen.
   Only for a KWin started with KWIN_SCREENSHOT_NO_PERMISSION_CHECKS=1. */
#include <cairo.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>
#include <unistd.h>

int main(int argc, char **argv) {
    sd_bus *bus;
    sd_bus_message *call = NULL, *reply = NULL;
    sd_bus_error error = SD_BUS_ERROR_NULL;
    int ends[2];
    const char *name = getenv("WAYLAND_DISPLAY");
    if ((argc != 2 && argc != 3) || !name || strncmp(name, "arpino-nested-", 14) ||
        pipe(ends) || sd_bus_open_user(&bus) < 0) return 2;
    sd_bus_message_new_method_call(bus, &call, "org.kde.KWin", "/org/kde/KWin/ScreenShot2",
                                   "org.kde.KWin.ScreenShot2", argc == 3 ? "CaptureScreen" : "CaptureActiveScreen");
    if (argc == 3) sd_bus_message_append(call, "s", argv[2]);
    sd_bus_message_append(call, "a{sv}h", 1, "native-resolution", "b", 1, ends[1]);
    if (sd_bus_call(bus, call, 0, &error, &reply) < 0) {
        fprintf(stderr, "%s\n", error.message);
        return 1;
    }
    close(ends[1]);
    sd_bus_message_unref(call);
    uint32_t width = 0, height = 0, stride = 0, format = 0;
    const char *key;
    sd_bus_message_enter_container(reply, 'a', "{sv}");
    while (sd_bus_message_enter_container(reply, 'e', "sv") > 0) {
        sd_bus_message_read(reply, "s", &key);
        uint32_t *into = !strcmp(key, "width") ? &width : !strcmp(key, "height") ? &height
            : !strcmp(key, "stride") ? &stride : !strcmp(key, "format") ? &format : NULL;
        if (into) sd_bus_message_read(reply, "v", "u", into);
        else sd_bus_message_skip(reply, "v");
        sd_bus_message_exit_container(reply);
    }
    /* KWin supplies a QImage. Its virtual output can use RGBX8888 (16)
       instead of Cairo's native ARGB word order. */
    if (!width || width > 32768 || !height || height > 32768 || stride < 4 * width ||
        stride > 4 * 32768 || format < 4 || (format > 6 && format < 16) || format > 18) {
        fprintf(stderr, "Unsupported KWin screenshot format %u, size %ux%u, stride %u\n",
                format, width, height, stride);
        return 1;
    }
    size_t size = (size_t)stride * height, done = 0;
    unsigned char *pixels = malloc(size ? size : 1);
    ssize_t got;
    while (done < size && (got = read(ends[0], pixels + done, size - done)) > 0) done += (size_t)got;
    if (done < size) return 1;
    if (format >= 16) {
        for (uint32_t y = 0; y < height; y++) {
            unsigned char *p = pixels + (size_t)y * stride;
            for (uint32_t x = 0; x < width; x++, p += 4) {
                uint32_t argb = ((uint32_t)p[3] << 24) | (p[0] << 16) | (p[1] << 8) | p[2];
                memcpy(p, &argb, sizeof(argb));
            }
        }
    }
    cairo_surface_t *image = cairo_image_surface_create_for_data(
        pixels, CAIRO_FORMAT_ARGB32, (int)width, (int)height, (int)stride);
    printf("%s: %ux%u\n", argv[1], width, height);
    return cairo_surface_write_to_png(image, argv[1]) != CAIRO_STATUS_SUCCESS;
}
