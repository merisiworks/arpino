#include "arpino_linux.h"
#include "GridOpening.h"
#include "Selection.h"

#include <errno.h>
#include <math.h>
#include <pango/pangocairo.h>
#include <string.h>

/* Text needs a font map; making one costs tens of milliseconds, so one is
   kept. Drawing happens on one thread at a time (the UI thread). */
static PangoContext *shared_context(void) {
    static PangoContext *context;
    if (!context) {
        PangoFontMap *map = pango_cairo_font_map_new();
        context = pango_font_map_create_context(map);
        pango_context_set_round_glyph_positions(context, FALSE);
        cairo_font_options_t *options = cairo_font_options_create();
        cairo_font_options_set_antialias(options, CAIRO_ANTIALIAS_GRAY);
        cairo_font_options_set_hint_style(options, CAIRO_HINT_STYLE_NONE);
        cairo_font_options_set_hint_metrics(options, CAIRO_HINT_METRICS_OFF);
        pango_cairo_context_set_font_options(context, options);
        cairo_font_options_destroy(options);
    }
    return context;
}

static PangoLayout *make_layout(const ArpinoDrawCommand *c, double size) {
    PangoLayout *layout = pango_layout_new(shared_context());
    PangoFontDescription *font = pango_font_description_new();
    pango_font_description_set_family_static(font, c->monospaced ? "monospace" : "sans-serif");
    pango_font_description_set_weight(font, (PangoWeight)c->fontWeight);
    pango_font_description_set_absolute_size(font, size * PANGO_SCALE);
    pango_layout_set_font_description(layout, font);
    pango_font_description_free(font);
    pango_layout_set_text(layout, c->text ? c->text : "", -1);
    if (c->wraps) {
        pango_layout_set_width(layout, (int)(c->width * PANGO_SCALE));
        pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR);
        pango_layout_set_alignment(layout, c->hAlign == 1 ? PANGO_ALIGN_CENTER
                                   : c->hAlign == 2 ? PANGO_ALIGN_RIGHT : PANGO_ALIGN_LEFT);
    }
    return layout;
}

/* Height of a capital letter: what the eye centres a key label by. The last
   few answers are kept, since a grid asks for the same one 256 times. */
static double cap_height(const ArpinoDrawCommand *c, double size) {
    static struct { double size, height; int weight, mono; } known[8];
    static int next;
    for (int i = 0; i < 8; i++)
        if (known[i].size == size && known[i].weight == c->fontWeight
            && known[i].mono == c->monospaced && known[i].height > 0) return known[i].height;
    ArpinoDrawCommand sample = *c;
    sample.text = "H";
    sample.wraps = 0;
    PangoLayout *layout = make_layout(&sample, size);
    PangoRectangle ink;
    pango_layout_get_extents(layout, &ink, NULL);
    g_object_unref(layout);
    double height = (double)ink.height / PANGO_SCALE;
    known[next].size = size;
    known[next].height = height;
    known[next].weight = c->fontWeight;
    known[next].mono = c->monospaced;
    next = (next + 1) % 8;
    return height;
}

static void rounded_path(cairo_t *cr, const ArpinoDrawCommand *c);

static void draw_text(cairo_t *cr, const ArpinoDrawCommand *c) {
    if (!c->text || !*c->text || c->fontSize <= 0) return;
    double size = c->fontSize;
    PangoLayout *layout = make_layout(c, size);
    PangoRectangle logical;
    pango_layout_get_extents(layout, NULL, &logical);
    if (c->wraps) {
        double least = c->minFontSize > 0 ? fmin(c->minFontSize, size) : size;
        while (size > least && logical.height > c->height * PANGO_SCALE) {
            size = fmax(least, size * 0.94);
            g_object_unref(layout);
            layout = make_layout(c, size);
            pango_layout_get_extents(layout, NULL, &logical);
        }
    }
    double width = (double)logical.width / PANGO_SCALE;
    double height = (double)logical.height / PANGO_SCALE;
    double x = c->x - (c->wraps ? 0 : (double)logical.x / PANGO_SCALE);
    if (!c->wraps) x += c->hAlign == 1 ? (c->width - width) / 2 : c->hAlign == 2 ? c->width - width : 0;
    double y;
    if (c->vAlign == 1 && pango_layout_get_line_count(layout) == 1) {
        double baseline = (double)pango_layout_get_baseline(layout) / PANGO_SCALE;
        y = c->y + (c->height + cap_height(c, size)) / 2 - baseline;
    } else {
        y = c->y + (c->vAlign == 1 ? (c->height - height) / 2 : c->vAlign == 2 ? c->height - height : 0);
    }
    if (c->textBacking[3] > 0) {
        // The status lies on a grid line. Back just the ink and a little
        // padding, including the true alignment offset from Pango.
        PangoRectangle ink;
        pango_layout_get_extents(layout, &ink, NULL);
        const double inset = size * 0.16;
        const double top = fmax(c->y, y + (double)ink.y / PANGO_SCALE - inset);
        const double bottom = fmin(c->y + c->height, y + (double)(ink.y + ink.height) / PANGO_SCALE + inset);
        ArpinoDrawCommand backing = {
            .x = x + (double)ink.x / PANGO_SCALE - size / 2, .y = top,
            .width = (double)ink.width / PANGO_SCALE + size, .height = fmax(0, bottom - top),
            .cornerRadius = size * 0.32
        };
        cairo_save(cr);
        cairo_set_source_rgba(cr, c->textBacking[0], c->textBacking[1], c->textBacking[2], c->textBacking[3]);
        rounded_path(cr, &backing);
        cairo_fill(cr);
        cairo_restore(cr);
    }
    cairo_move_to(cr, x, y);
    pango_cairo_show_layout(cr, layout);
    g_object_unref(layout);
}

/* Mirror pendingDragOriginLayer in the Mac renderer. An open link marks
   the preview origin. Only the input path knows if a button is held. */
static void draw_drag_origin(cairo_t *cr, const ArpinoDrawCommand *c) {
    const double x = c->x + c->width / 2, y = c->y + c->height / 2;
    const double radius = c->width * 0.24;
    cairo_save(cr);
    cairo_set_line_width(cr, c->strokeWidth);
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
    cairo_new_sub_path(cr);
    cairo_arc(cr, x, y, radius, M_PI * 0.15, M_PI * 1.85);
    cairo_move_to(cr, x + radius * 0.75, y - radius * 0.75);
    cairo_line_to(cr, c->x + c->width - c->strokeWidth, c->y + c->strokeWidth);
    cairo_stroke(cr);
    cairo_restore(cr);
}

static void rounded_path(cairo_t *cr, const ArpinoDrawCommand *c) {
    double r = fmax(0, fmin(c->cornerRadius, fmin(c->width, c->height) / 2));
    cairo_new_sub_path(cr);
    cairo_arc(cr, c->x + c->width - r, c->y + r, r, -M_PI / 2, 0);
    cairo_arc(cr, c->x + c->width - r, c->y + c->height - r, r, 0, M_PI / 2);
    cairo_arc(cr, c->x + r, c->y + c->height - r, r, M_PI / 2, M_PI);
    cairo_arc(cr, c->x + r, c->y + r, r, M_PI, 3 * M_PI / 2);
    cairo_close_path(cr);
}

/* A horizontal or vertical line covers whole pixels, so it is as sharp as the
   screen allows. Its width is rounded, never below one pixel. */
static void draw_line(cairo_t *cr, const ArpinoDrawCommand *c) {
    double width = c->strokeWidth, x = c->x, y = c->y, x2 = c->x2, y2 = c->y2;
    int upright = x == x2, level = y == y2;
    if (upright || level) {
        width = fmax(1, round(width));
        double *across = upright ? &x : &y;
        double centre = round(*across - width / 2) + width / 2;
        if (upright) x = x2 = centre; else y = y2 = centre;
    }
    cairo_set_line_width(cr, width);
    if (c->dashCount > 0) cairo_set_dash(cr, c->dash, c->dashCount > 4 ? 4 : c->dashCount, 0);
    cairo_move_to(cr, x, y);
    cairo_line_to(cr, x2, y2);
    cairo_stroke(cr);
    cairo_set_dash(cr, NULL, 0, 0);
}

/* Mac OverlayEdgeGlowArtwork, sampled at physical pixel centres. Use four
   disjoint strips so a 4K opening never needs a second full-screen buffer. */
static uint32_t glow_pixel(const ArpinoDrawCommand *c, double x, double y) {
    const double dx = fmin(x, c->width - x), dy = fmin(y, c->height - y);
    const double rx = c->cornerRadius - dx, ry = c->cornerRadius - dy;
    const double distance = rx > 0 && ry > 0 ? c->cornerRadius - hypot(rx, ry) : fmin(dx, dy);
    if (distance < 0 || distance >= c->strokeWidth) return 0;

    const double alpha = c->a * arpino_glow_fade(distance / c->strokeWidth);
    const double turn = atan2(y - c->height / 2, x - c->width / 2) / (2 * M_PI) + 0.25;
    const double position = (turn - floor(turn)) * 4;
    const int index = (int)position;
    const double mix = position - index;
    const uint32_t start = c->glowRGB[index % 4], end = c->glowRGB[(index + 1) % 4];
    uint32_t pixel = (uint32_t)(alpha * 255 + 0.5) << 24;
    for (int shift = 0; shift < 24; shift += 8) {
        const double a = (start >> shift) & 255, b = (end >> shift) & 255;
        pixel |= (uint32_t)((a + (b - a) * mix) * alpha + 0.5) << shift;
    }
    return pixel;
}

static void glow_strip(cairo_t *cr, const ArpinoDrawCommand *c, int left, int top, int w, int h) {
    if (w < 1 || h < 1) return;
    cairo_surface_t *strip = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    if (cairo_surface_status(strip) == CAIRO_STATUS_SUCCESS) {
        unsigned char *pixels = cairo_image_surface_get_data(strip);
        const int stride = cairo_image_surface_get_stride(strip);
        for (int y = 0; y < h; y++) {
            uint32_t *row = (uint32_t *)(pixels + (size_t)stride * y);
            for (int x = 0; x < w; x++) row[x] = glow_pixel(c, left + x + 0.5, top + y + 0.5);
        }
        cairo_surface_mark_dirty(strip);
        cairo_set_source_surface(cr, strip, c->x + left, c->y + top);
        cairo_rectangle(cr, c->x + left, c->y + top, w, h);
        cairo_fill(cr);
    }
    cairo_surface_destroy(strip);
}

static void draw_glow(cairo_t *cr, const ArpinoDrawCommand *c) {
    if (!(c->width >= 2 && c->width <= ARPINO_MAX_SIDE && c->height >= 2 && c->height <= ARPINO_MAX_SIDE
          && c->strokeWidth > 0 && c->strokeWidth <= ARPINO_MAX_SIDE
          && c->a > 0 && c->a <= 1 && isfinite(c->cornerRadius))) return;
    const int w = (int)c->width, h = (int)c->height;
    const int band = (int)fmin(ceil(c->strokeWidth), fmin(w, h) / 2);
    glow_strip(cr, c, 0, 0, w, band);
    glow_strip(cr, c, 0, h - band, w, band);
    glow_strip(cr, c, 0, band, band, h - 2 * band);
    glow_strip(cr, c, w - band, band, band, h - 2 * band);
}

void arpino_paint_commands(cairo_t *cr, const ArpinoDrawCommand *commands, int count) {
    for (int i = 0; i < count; i++) {
        const ArpinoDrawCommand *c = &commands[i];
        cairo_set_source_rgba(cr, c->r, c->g, c->b, c->a);
        switch (c->kind) {
        case ARPINO_DRAW_LOUPE:
            if (c->sample && c->sampleWidth > 0 && c->sampleHeight > 0 && c->sampleWidth <= 4096
                && c->sampleHeight <= 4096 && c->width > 0 && c->height > 0) {
                cairo_surface_t *crop = cairo_image_surface_create_for_data((uint8_t *)c->sample, CAIRO_FORMAT_RGB24,
                    c->sampleWidth, c->sampleHeight, c->sampleWidth * 4);
                cairo_save(cr);
                cairo_translate(cr, c->x, c->y);
                cairo_scale(cr, c->width / c->sampleWidth, c->height / c->sampleHeight);
                cairo_set_source_surface(cr, crop, 0, 0);
                cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BILINEAR);
                cairo_pattern_set_extend(cairo_get_source(cr), CAIRO_EXTEND_PAD);
                cairo_rectangle(cr, 0, 0, c->sampleWidth, c->sampleHeight);
                cairo_fill(cr);
                cairo_restore(cr);
                cairo_surface_destroy(crop);
            }
            break;
        case ARPINO_DRAW_CUTOUT:
            cairo_save(cr);
            cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR);
            cairo_rectangle(cr, c->x, c->y, c->width, c->height);
            cairo_fill(cr);
            cairo_restore(cr);
            break;
        case ARPINO_DRAW_FILL_RECT:
            cairo_rectangle(cr, c->x, c->y, c->width, c->height);
            cairo_fill(cr);
            break;
        case ARPINO_DRAW_EDGE_GLOW:
            draw_glow(cr, c);
            break;
        case ARPINO_DRAW_SELECTION:
            arpino_selection_shadow(cr, c);
            break;
        case ARPINO_DRAW_DRAG_ORIGIN:
            draw_drag_origin(cr, c);
            break;
        case ARPINO_DRAW_STROKE_LINE:
            draw_line(cr, c);
            break;
        case ARPINO_DRAW_FILL_ROUNDED_RECT:
            rounded_path(cr, c);
            cairo_fill(cr);
            break;
        case ARPINO_DRAW_STROKE_ROUNDED_RECT:
            rounded_path(cr, c);
            cairo_set_line_width(cr, c->strokeWidth);
            cairo_stroke(cr);
            break;
        case ARPINO_DRAW_TEXT:
            draw_text(cr, c);
            break;
        default:
            break;
        }
    }
}

int arpino_render(const ArpinoDrawCommand *commands, int count, int width, int height,
                  void *pixels, int stride) {
    if (!pixels || width <= 0 || height <= 0 || width > ARPINO_MAX_SIDE || height > ARPINO_MAX_SIDE
        || stride < width * 4) return -EINVAL;
    memset(pixels, 0, (size_t)stride * (size_t)height);
    cairo_surface_t *surface = cairo_image_surface_create_for_data(
        pixels, CAIRO_FORMAT_ARGB32, width, height, stride);
    cairo_t *cr = cairo_create(surface);
    arpino_paint_commands(cr, commands, count);
    int failed = cairo_status(cr) != CAIRO_STATUS_SUCCESS;
    cairo_destroy(cr);
    cairo_surface_flush(surface);
    cairo_surface_destroy(surface);
    return failed ? -EIO : 0;
}

void arpino_render_warm_up(void) {
    uint32_t pixels[64 * 64];
    ArpinoDrawCommand c = {.kind = ARPINO_DRAW_TEXT, .width = 64, .height = 64, .a = 1,
        .text = "ABCDEFGHIJKLMNOPQRSTUVWXYZ;,./", .fontSize = 20, .fontWeight = 600, .hAlign = 1, .vAlign = 1};
    arpino_render(&c, 1, 64, 64, pixels, 64 * 4);
}

int arpino_write_png(const char *path, void *pixels, int width, int height, int stride) {
    cairo_surface_t *surface = cairo_image_surface_create_for_data(
        pixels, CAIRO_FORMAT_ARGB32, width, height, stride);
    cairo_status_t status = cairo_surface_write_to_png(surface, path);
    cairo_surface_destroy(surface);
    return status == CAIRO_STATUS_SUCCESS ? 0 : -EIO;
}
