/* Verify motion at exact times without relying on compositor frame timing. */
#include "Selection.h"

#include <assert.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { SIDE = 128 };
static uint32_t pixels[SIDE][SIDE];
static ArpinoDrawCommand commands[] = {
    {.kind = ARPINO_DRAW_FILL_RECT, .width = SIDE, .height = SIDE, .a = 1},
    {.kind = ARPINO_DRAW_SELECTION, .x = 20, .y = 20, .width = 80, .height = 80, .cornerRadius = 5,
        .r = 1, .a = 1, .selection = {.x = 16, .y = 16, .width = 92, .height = 92, .blur = 6,
        .restingOpacity = 0.16, .peakOpacity = 0.42, .transitionMilliseconds = 80, .pulseMilliseconds = 200}},
    {.kind = ARPINO_DRAW_FILL_ROUNDED_RECT, .x = 20, .y = 20, .width = 80, .height = 80, .cornerRadius = 5,
        .g = 1, .a = 1},
    {.kind = ARPINO_DRAW_STROKE_ROUNDED_RECT, .x = 21, .y = 21, .width = 78, .height = 78, .cornerRadius = 4,
        .strokeWidth = 2, .r = 1, .a = 1},
    {.kind = ARPINO_DRAW_FILL_RECT, .x = 18, .y = 45, .width = 80, .height = 10, .b = 1, .a = 1}
};

static cairo_surface_t *read_capture(const char *path) {
    cairo_surface_t *image = cairo_image_surface_create_from_png(path);
    assert(cairo_surface_status(image) == CAIRO_STATUS_SUCCESS);
    assert(cairo_image_surface_get_width(image) == 3840 && cairo_image_surface_get_height(image) == 2160);
    return image;
}

static const uint32_t *row(cairo_surface_t *image, int y) {
    return (const uint32_t *)(cairo_image_surface_get_data(image) + y * cairo_image_surface_get_stride(image));
}

/* A compositor transition can move the entire layer independently of our
   backing buffer. The first two pixels and the unaffected status must stay
   where they will be after the motion finishes. */
static void check_placement(char **paths) {
    for (int i = 0; i < 2; ++i) {
        cairo_surface_t *opening = read_capture(paths[i]);
        assert((row(opening, 2)[2400] & 0xffffff) != 0);
        cairo_surface_destroy(opening);
    }
    cairo_surface_t *enter = read_capture(paths[2]), *settled = read_capture(paths[3]);
    assert((row(enter, 96)[55] & 0xffffff) != 0);
    for (int y = 160; y < 2160; ++y) assert(!memcmp(row(enter, y), row(settled, y), 3840 * 4));
    cairo_surface_destroy(enter);
    cairo_surface_destroy(settled);
    puts("PASS   The compositor kept the first visible grid and selection in place");
}

static void check_drag_origin(void) {
    for (int scale = 1; scale <= 2; ++scale) {
        ArpinoDrawCommand origin = {
            .kind = ARPINO_DRAW_DRAG_ORIGIN, .x = 64 - 14 * scale, .y = 64 - 14 * scale,
            .width = 28 * scale, .height = 28 * scale, .strokeWidth = 2 * scale, .g = 1, .a = 1
        };
        assert(!arpino_render(&origin, 1, SIDE, SIDE, pixels, SIDE * 4));
        assert(pixels[64][64] == 0);                                  /* centre */
        assert((pixels[64][64 - 7 * scale] & 0xff00) != 0);           /* left arc */
        assert(pixels[64][64 + 7 * scale] == 0);                      /* open link */
        assert(pixels[64 - 9 * scale][64 + 9 * scale] != 0);         /* tether */
        assert(!arpino_render(NULL, 0, SIDE, SIDE, pixels, SIDE * 4));
        assert(pixels[64][64 - 7 * scale] == 0);
    }
    puts("PASS   Pending drag origin, open link, tether and clear");
}

int main(int argc, char **argv) {
    if (argc == 5) {
        check_placement(argv + 1);
        return 0;
    }
    assert(argc == 1);
    check_drag_origin();
    assert(!arpino_render(commands, 5, SIDE, SIDE, pixels, SIDE * 4));
    unsigned rest = pixels[60][19] >> 16 & 255;
    assert(rest > 0 && pixels[60][15] == 0xff000000);
    assert(pixels[60][60] == 0xff00ff00);
    assert(!arpino_prepare_selection(commands, INT_MIN, 1, SIDE, SIDE));
    assert(!arpino_prepare_selection(commands, 3, 1, SIDE, SIDE));
    assert(!arpino_prepare_selection(commands, 5, 1, 50, 50));
    ArpinoSelection *s = arpino_prepare_selection(commands, 5, 1, SIDE, SIDE);
    assert(s);
    /* It owns every pixel it needs, including the unaffected foreground. */
    commands[1].selection.blur = NAN;
    commands[2].g = 0;
    commands[4].b = 0;
    assert(!arpino_prepare_selection(commands, 5, 1, SIDE, SIDE));
    cairo_surface_t *canvas = cairo_image_surface_create_for_data(
        (unsigned char *)pixels, CAIRO_FORMAT_ARGB32, SIDE, SIDE, SIDE * 4);
    cairo_t *cr = cairo_create(canvas);
    unsigned peak = 0;
    for (int ms = 0; ms <= 250; ++ms) {
        arpino_draw_selection(cr, s, ms);
        cairo_surface_flush(canvas);
        assert(cairo_status(cr) == CAIRO_STATUS_SUCCESS);
        assert(pixels[60][15] == 0xff000000 && pixels[60][108] == 0xff000000);
        assert(pixels[50][18] == 0xff0000ff && pixels[50][60] == 0xff0000ff);
        unsigned green = pixels[60][60] >> 8 & 255, glow = pixels[60][19] >> 16 & 255;
        if (ms == 0) assert(green >= 139 && green <= 141);
        if (ms >= 80) assert(green == 255);
        if (ms == 70) peak = glow;
        if (ms > 80) assert(glow <= peak + 1);
        if (ms >= 200) assert(glow <= rest + 1 && glow + 1 >= rest);
    }
    assert(peak > 2 * rest);
    cairo_destroy(cr);
    cairo_surface_destroy(canvas);
    arpino_destroy_selection(s);
    puts("PASS   Selection fade, pulse timing, viewport clip, foreground and independent lifetime");
}
