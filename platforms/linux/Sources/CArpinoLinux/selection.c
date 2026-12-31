#include "Selection.h"

#include <math.h>
#include <stdlib.h>

/* Only the selected row or cell and its outer glow change. Cache that crop
   in drawing order, so labels, reticles and guidance never pulse or move.
   Four 32-bit crops have a combined hard limit of 32 MiB. */
typedef struct {
    int x, y, width, height;
} Crop;

struct ArpinoSelection {
    Crop crop;
    ArpinoSelectionStyle style;
    cairo_surface_t *layers[4];
};

static int bounds(const ArpinoDrawCommand *c, Crop *box) {
    const ArpinoSelectionStyle *s = &c->selection;
    if (!(c->width > 0 && c->height > 0 && c->cornerRadius >= 0 &&
          c->cornerRadius <= fmin(c->width, c->height) / 2 &&
          s->x >= 0 && s->y >= 0 && s->width > 0 && s->height > 0 &&
          s->x + s->width <= ARPINO_MAX_SIDE && s->y + s->height <= ARPINO_MAX_SIDE &&
          c->x >= s->x && c->x + c->width <= s->x + s->width + 0.001 &&
          c->y >= s->y && c->y + c->height <= s->y + s->height + 0.001 &&
          s->blur > 0 && s->blur <= 128 && s->restingOpacity >= 0 &&
          s->peakOpacity >= s->restingOpacity && s->peakOpacity <= 1)) return 0;
    double pad = ceil(3 * s->blur);
    box->x = (int)floor(fmax(s->x, c->x - pad));
    box->y = (int)floor(fmax(s->y, c->y - pad));
    box->width = (int)ceil(fmin(s->x + s->width, c->x + c->width + pad)) - box->x;
    box->height = (int)ceil(fmin(s->y + s->height, c->y + c->height + pad)) - box->y;
    return box->width > 0 && box->height > 0 && box->width * box->height <= 2097152;
}

/* Sample the Gaussian falloff normal to the outside of a rounded rectangle.
   Keep the inside clear, including when a colorway has translucent fill. */
void arpino_selection_shadow(cairo_t *cr, const ArpinoDrawCommand *c) {
    Crop box;
    if (!bounds(c, &box)) return;
    cairo_surface_t *mask = cairo_image_surface_create(CAIRO_FORMAT_A8, box.width, box.height);
    if (cairo_surface_status(mask) == CAIRO_STATUS_SUCCESS) {
        const double radius = c->cornerRadius, blur = c->selection.blur;
        const double cx = c->x + c->width / 2, cy = c->y + c->height / 2;
        const double innerX = c->width / 2 - radius, innerY = c->height / 2 - radius;
        unsigned char falloff[256];
        for (int i = 0; i < 256; ++i)
            falloff[i] = (unsigned char)round(127.5 * erfc(3.0 * i / (255 * M_SQRT2)));
        unsigned char *pixels = cairo_image_surface_get_data(mask);
        int stride = cairo_image_surface_get_stride(mask);
        for (int y = 0; y < box.height; ++y) {
            double dy = fmax(0, fabs(box.y + y + 0.5 - cy) - innerY);
            unsigned char *row = pixels + (size_t)y * stride;
            for (int x = 0; x < box.width; ++x) {
                double dx = fmax(0, fabs(box.x + x + 0.5 - cx) - innerX);
                double distance = sqrt(dx * dx + dy * dy) - radius;
                if (distance >= 0 && distance < 3 * blur) row[x] = falloff[(int)(distance * 85 / blur)];
            }
        }
        cairo_surface_mark_dirty(mask);
        cairo_set_source_rgba(cr, c->r, c->g, c->b, c->a * c->selection.restingOpacity);
        cairo_mask_surface(cr, mask, box.x, box.y);
    }
    cairo_surface_destroy(mask);
}

void arpino_destroy_selection(ArpinoSelection *s) {
    if (!s) return;
    for (int i = 0; i < 4; ++i) if (s->layers[i]) cairo_surface_destroy(s->layers[i]);
    free(s);
}

static cairo_surface_t *layer(Crop crop, const ArpinoDrawCommand *commands, int count) {
    cairo_surface_t *result = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, crop.width, crop.height);
    cairo_t *cr = cairo_create(result);
    cairo_translate(cr, -crop.x, -crop.y);
    arpino_paint_commands(cr, commands, count);
    int ok = cairo_status(cr) == CAIRO_STATUS_SUCCESS;
    cairo_destroy(cr);
    if (ok) return result;
    cairo_surface_destroy(result);
    return NULL;
}

ArpinoSelection *arpino_prepare_selection(const ArpinoDrawCommand *list, int count,
                                          int marker, int width, int height) {
    if (!list || count < 3 || marker < 0 || marker > count - 3 || list[marker].kind != ARPINO_DRAW_SELECTION ||
        list[marker + 1].kind != ARPINO_DRAW_FILL_ROUNDED_RECT ||
        list[marker + 2].kind != ARPINO_DRAW_STROKE_ROUNDED_RECT) return NULL;
    ArpinoDrawCommand glow = list[marker];
    const ArpinoSelectionStyle *style = &glow.selection;
    Crop box;
    if (!bounds(&glow, &box) || box.x + box.width > width || box.y + box.height > height ||
        style->transitionMilliseconds <= 0 || style->pulseMilliseconds < style->transitionMilliseconds ||
        style->pulseMilliseconds > 250) return NULL;

    ArpinoSelection *s = calloc(1, sizeof *s);
    if (!s) return NULL;
    s->crop = box;
    s->style = *style;
    glow.selection.restingOpacity = glow.selection.peakOpacity = 1;
    s->layers[0] = layer(box, list, marker);
    s->layers[1] = layer(box, &glow, 1);
    s->layers[2] = layer(box, list + marker + 1, 2);
    s->layers[3] = layer(box, list + marker + 3, count - marker - 3);
    for (int i = 0; i < 4; ++i) if (!s->layers[i]) {
        arpino_destroy_selection(s);
        return NULL;
    }
    return s;
}

/* Core Animation easeOut and easeInEaseOut both have y controls at 0 and 1. */
static double eased(double t, int easeIn) {
    if (t <= 0 || t >= 1) return t <= 0 ? 0 : 1;
    double low = 0, high = 1;
    for (int i = 0; i < 16; ++i) {
        double u = (low + high) / 2, v = 1 - u;
        double x = 3 * v * u * ((easeIn ? 0.42 : 0) * v + 0.58 * u) + u * u * u;
        if (x < t) low = u;
        else high = u;
    }
    double u = (low + high) / 2;
    return u * u * (3 - 2 * u);
}

void arpino_draw_selection(cairo_t *cr, const ArpinoSelection *s, double elapsed) {
    const ArpinoSelectionStyle *style = &s->style;
    double phase = elapsed / style->pulseMilliseconds;
    double rise = phase <= 0.35 ? eased(phase / 0.35, 0) : 1 - eased((phase - 0.35) / 0.65, 1);
    double pulse = style->restingOpacity + (style->peakOpacity - style->restingOpacity) * rise;
    double alpha = 0.55 + 0.45 * eased(elapsed / style->transitionMilliseconds, 0);
    double opacity[4] = {1, pulse * alpha, alpha, 1};
    cairo_save(cr);
    cairo_rectangle(cr, s->crop.x, s->crop.y, s->crop.width, s->crop.height);
    cairo_clip(cr);
    for (int i = 0; i < 4; ++i) {
        cairo_set_operator(cr, i ? CAIRO_OPERATOR_OVER : CAIRO_OPERATOR_SOURCE);
        cairo_set_source_surface(cr, s->layers[i], s->crop.x, s->crop.y);
        cairo_paint_with_alpha(cr, opacity[i]);
    }
    cairo_restore(cr);
}
