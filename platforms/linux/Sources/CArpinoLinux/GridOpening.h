#ifndef ARPINO_GRID_OPENING_H
#define ARPINO_GRID_OPENING_H

/* Pure presentation math shared by the Wayland surface and the Qt preview.
   Each rectangle covers a disjoint part of the finished, premultiplied image.
   Projection affects only the artwork. Core owns the settled geometry. */
#include "include/arpino_linux.h"
#include <math.h>

typedef struct {
    int x, y, width, height;
    double alpha;
} ArpinoOpeningRect;

typedef struct {
    int count;
    ArpinoOpeningRect rects[16]; /* at most 4 by 4 buckets */
} ArpinoOpeningMask;

static inline int arpino_opening_valid(const ArpinoGridOpening *g, int w, int h) {
    return g && g->milliseconds > 0 && g->milliseconds <= 1000
        && g->x >= 0 && g->width > 0 && g->x + g->width <= w
        && g->y >= 0 && g->height > 0 && g->y + g->height <= h
        && g->startScale > 0 && g->startScale <= 1
        && g->columns >= 1 && g->columns <= 64 && g->rows >= 1 && g->rows <= 64;
}

static inline double arpino_arrival(double t) {
    t = fmin(1, fmax(0, t));
    // Keep the initial commit visible, even on a stalled compositor.
    return 0.32 + 0.68 * t * t * (3 - 2 * t);
}

static inline void arpino_band(ArpinoOpeningMask *m, int x, int y, int right, int bottom, double alpha) {
    if (right > x && bottom > y) {
        ArpinoOpeningRect rect = {x, y, right - x, bottom - y, alpha};
        m->rects[m->count++] = rect;
    }
}

/* Invert the time axis before sampling the Mac timing curves. */
static inline double arpino_bezier(double t, double x1, double y1, double x2, double y2) {
    if (t <= 0 || t >= 1) return t;
    double low = 0, high = 1;
    for (int i = 0; i < 15; ++i) {
        double u = (low + high) / 2, v = 1 - u;
        if (3 * u * v * (v * x1 + u * x2) + u * u * u < t) low = u;
        else high = u;
    }
    double u = (low + high) / 2, v = 1 - u;
    return 3 * u * v * (v * y1 + u * y2) + u * u * u;
}

static inline double arpino_ease(double t) {
    return arpino_bezier(t, 0.25, 0.1, 0.25, 1);
}

static inline double arpino_bloom(double t, double peak, double resting) {
    if (t < 0.4) return peak * arpino_bezier(t / 0.4, 0, 0, 0.58, 1);
    double settle = arpino_bezier((t - 0.4) / 0.6, 0.42, 0, 0.58, 1);
    return peak + (resting - peak) * settle;
}

static inline double arpino_glow_fade(double depth) {
    double t = fmin(1, fmax(0, (depth - 0.15) / 0.85));
    double fade = 1 - t * t * (3 - 2 * t);
    return fade * fade;
}

static inline void arpino_opening_mask(ArpinoOpeningMask *m, const ArpinoGridOpening *g,
                                        int w, int h, double t) {
    m->count = 0;
    if (!arpino_opening_valid(g, w, h) || !(t >= 0 && t < 1)) return;
    if (!g->buckets) {
        arpino_band(m, 0, 0, w, h, 0.32 + 0.68 * arpino_ease(t));
        return;
    }

    // Mac OverlayRenderBuckets.Schedule. Up to four groups along the longer
    // axis, ordered clockwise within each ring, starting at twelve o'clock.
    int size = ((g->columns > g->rows ? g->columns : g->rows) + 3) / 4;
    int nx = (g->columns + size - 1) / size, ny = (g->rows + size - 1) / size;
    int n = nx * ny;
    double ring[16], angle[16];
    const double pi = 3.141592653589793;
    for (int i = 0; i < n; ++i) {
        double dx = i % nx + 0.5 - nx / 2.0, dy = i / nx + 0.5 - ny / 2.0;
        ring[i] = fmax(fabs(dx), fabs(dy));
        angle[i] = fmod(atan2(dx, -dy) + 2 * pi, 2 * pi);
    }
    const double spacing = 0.65 * 0.6;
    double time = 0.5 * (1 - cos(pi * t)) * (1 + (n - 1) * spacing);
    for (int i = 0; i < n; ++i) {
        int rank = 0;
        for (int j = 0; j < n; ++j)
            if (ring[j] < ring[i] || (ring[j] == ring[i] && angle[j] < angle[i])) ++rank;
        int col = i % nx, row = i / nx;
        int x = col == 0 ? 0 : (int)round(g->x + g->width * (col * size) / g->columns);
        int y = row == 0 ? 0 : (int)round(g->y + g->height * (row * size) / g->rows);
        int r = col + 1 == nx ? w : (int)round(g->x + g->width * ((col + 1) * size) / g->columns);
        int b = row + 1 == ny ? h : (int)round(g->y + g->height * ((row + 1) * size) / g->rows);
        arpino_band(m, x, y, r, b, arpino_arrival((time - rank * spacing) / 0.16));
    }
}
#endif
