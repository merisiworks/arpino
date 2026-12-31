// Deterministic samples of the Current entrance. This runs without a display.
#include "Expansion.h"
#include "GridProjection.h"

#include <assert.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static void projection(void) {
    ArpinoGridOpening g = {20, 10, 1280, 720, 0.035, 16, 16, 600, 0, {0.65, 1.8, 1, 1, 2, 5}};
    assert(arpino_has_depth(&g));
    // Mac OverlayGridLineExpansion.Warp at (980, 280), with interpolation
    // between the 17 keyframes after applying the Current timing function.
    const double times[] = {0, 0.2, 0.4, 0.5, 0.6, 1};
    const double xs[] = {671.2, 782.909993, 946.467472, 970.497904, 977.339399, 980};
    const double ys[] = {366.85, 335.431564, 289.431023, 282.672464, 280.748294, 280};
    for (int i = 0; i < 6; ++i) {
        ArpinoProjection p = arpino_projection(&g, times[i]);
        ArpinoGridPoint point = arpino_project(&p, 980, 280);
        assert(fabs(point.x - xs[i]) < 0.03 && fabs(point.y - ys[i]) < 0.03);
    }
    for (int ms = 0; ms <= 600; ++ms) {
        ArpinoProjection p = arpino_projection(&g, ms / 600.);
        ArpinoGridPoint path[ARPINO_LINE_STEPS + 1], border[ARPINO_BORDER_POINTS];
        arpino_project_line(&p, path, 20, 10, 1300, 10);
        arpino_project_border(&p, border, 20, 10, 1280, 720, 14);
        for (int i = 0; i < ARPINO_BORDER_POINTS; ++i) {
            ArpinoGridPoint b = border[i];
            assert(b.scale > 0 && b.x >= 20 && b.x <= 1300 && b.y >= 10 && b.y <= 730);
        }
        ArpinoGridPoint middle = arpino_project(&p, 660, 370);
        assert(middle.x == 660 && middle.y == 370);
        if (ms == 180) assert(path[16].y + 15 < path[0].y);
        if (ms == 600) assert(path[0].x == 20 && path[16].y == 10 && path[32].x == 1300);
    }
    assert(arpino_bloom(0, 1, 0.72) == 0);
    assert(arpino_bloom(0.4, 1, 0.72) == 1);
    assert(arpino_bloom(1, 1, 0.72) == 0.72);
    g.expansion.depthFraction = 1.7;
    assert(!arpino_has_depth(&g));
    g.expansion.depthFraction = NAN;
    assert(!arpino_has_depth(&g));
}

static void drawing(void) {
    ArpinoGridOpening grid = {8, 8, 320, 180, 0.035, 2, 2, 600, 0, {0.65, 1.8, 1, 2, 3, 6}};
    char text[] = "A";
    ArpinoDrawCommand list[] = {
        {.kind=ARPINO_DRAW_FILL_RECT, .x=8, .y=8, .width=320, .height=180, .a=0.5},
        {.kind=ARPINO_DRAW_EDGE_GLOW, .x=8, .y=8, .width=320, .height=180, .a=0.72,
         .cornerRadius=10, .strokeWidth=8, .glowRGB={0x0000ff,0x00ff00,0xff0000,0xffff00}},
        {.kind=ARPINO_DRAW_STROKE_LINE, .x=8, .y=98, .x2=328, .y2=98, .strokeWidth=2, .g=1, .a=1},
        {.kind=ARPINO_DRAW_FILL_ROUNDED_RECT, .x=232, .y=45, .width=32, .height=16, .r=1, .a=1, .cornerRadius=3},
        {.kind=ARPINO_DRAW_STROKE_ROUNDED_RECT, .x=233, .y=46, .width=30, .height=14, .r=1, .a=1, .strokeWidth=1},
        {.kind=ARPINO_DRAW_TEXT, .x=232, .y=45, .width=32, .height=16, .text=text, .fontSize=10, .a=1},
        {.kind=ARPINO_DRAW_FILL_RECT, .x=30, .y=178, .width=5, .height=5, .b=1, .a=1},
    };
    assert(!arpino_prepare_expansion(list, INT_MIN, &grid, 336, 196));
    assert(!arpino_prepare_expansion(list, 5, &grid, 336, 196));
    ArpinoGridOpening bad = grid;
    bad.expansion.firstLabel = INT_MAX;
    assert(!arpino_prepare_expansion(list, 7, &bad, 336, 196));
    bad = grid;
    bad.expansion.firstLine = 1;
    assert(!arpino_prepare_expansion(list, 7, &bad, 336, 196));
    list[3].width = NAN;
    assert(!arpino_prepare_expansion(list, 7, &grid, 336, 196));
    list[3].width = 32;
    ArpinoExpansion *art = arpino_prepare_expansion(list, 7, &grid, 336, 196);
    assert(art);
    memset(list, 0, sizeof(list));
    text[0] = 0;
    static uint32_t pixels[196][336];
    cairo_surface_t *image = cairo_image_surface_create_for_data(
        (unsigned char *)pixels, CAIRO_FORMAT_ARGB32, 336, 196, sizeof(pixels[0]));
    cairo_t *cr = cairo_create(image);
    for (int i = 0; i <= 120; ++i) {
        memset(pixels, 0xff, sizeof(pixels));
        cairo_surface_mark_dirty(image);
        arpino_draw_expansion(cr, art, i / 120.);
        cairo_surface_flush(image);
        assert(cairo_status(cr) == CAIRO_STATUS_SUCCESS);
        assert(pixels[0][0] == 0 && pixels[193][332] == 0);
        assert(pixels[180][32] == 0xff0000ff);
        if (i == 48) {
            ArpinoProjection p = arpino_projection(&grid, 0.4);
            ArpinoGridPoint button = arpino_project(&p, 248, 53);
            assert((pixels[(int)button.y][(int)button.x + 5] & 0xff0000) == 0xff0000);
            assert((pixels[9][168] & 0xffffff) == 0); // Nothing left at the old edge.
            ArpinoGridPoint top = arpino_project(&p, 168, 10);
            assert((pixels[(int)top.y][168] & 0xff) > 64);
        }
        if (i == 120) assert((pixels[98][160] & 0xff00) == 0xff00 && pixels[53][253] == 0xffff0000);
    }
    cairo_destroy(cr);
    cairo_surface_destroy(image);
    arpino_destroy_expansion(art);
}

int main(void) {
    projection();
    drawing();
    puts("PASS   Projected lines, labels, border, glow, foreground and artwork lifetime");
}
