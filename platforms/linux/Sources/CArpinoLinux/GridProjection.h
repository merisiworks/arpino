#ifndef ARPINO_GRID_PROJECTION_H
#define ARPINO_GRID_PROJECTION_H

#include "GridOpening.h"

/* OverlayGridLineExpansion.Warp in the Mac presenter. Interpolate between
   adjacent samples, rather than applying an affine scale to the whole frame.
   The line paths and label centres share the same curved surface. */
typedef struct { double x, y, scale; } ArpinoGridPoint;
typedef struct {
    double cx, cy, halfWidth, halfHeight;
    double unfold[2], depth[2], fraction;
} ArpinoProjection;

static inline int arpino_has_depth(const ArpinoGridOpening *g) {
    return g && !g->buckets && g->startScale > 0 && g->startScale < 1 &&
        isfinite(g->expansion.perspectiveFraction) && g->expansion.perspectiveFraction > 0 &&
        g->expansion.depthFraction >= 0 && g->expansion.depthFraction < 0.9 * g->expansion.perspectiveFraction;
}

static inline ArpinoProjection arpino_projection(const ArpinoGridOpening *g, double t) {
    const double pi = 3.141592653589793;
    double sample = 16 * arpino_ease(fmin(1, fmax(0, t)));
    double camera = g->expansion.depthFraction / g->expansion.perspectiveFraction;
    ArpinoProjection p;
    p.halfWidth = g->width / 2;
    p.halfHeight = g->height / 2;
    p.cx = g->x + p.halfWidth;
    p.cy = g->y + p.halfHeight;
    p.fraction = sample - floor(sample);
    for (int i = 0; i < 2; ++i) {
        double progress = (floor(sample) + i) / 16;
        double time = progress <= 0.6 ? 0.5 * progress / 0.6 : 0.5 + 0.5 * (progress - 0.6) / 0.4;
        // The two samples nearest the peak are at 9/16 and 10/16.
        p.depth[i] = progress >= 1 ? 0 : camera * sin(pi * time) / sin(pi * 0.46875);
        p.unfold[i] = progress >= 1 ? 1 : g->startScale + (1 - g->startScale) * progress;
    }
    return p;
}

static inline ArpinoGridPoint arpino_project(const ArpinoProjection *p, double x, double y) {
    double dx = x - p->cx, dy = y - p->cy;
    double nx = dx / p->halfWidth, ny = dy / p->halfHeight;
    double surface = 1 - 2.2 * fmin(1, (nx * nx + ny * ny) / 2);
    double a = p->unfold[0] / (1 - p->depth[0] * surface);
    double b = p->unfold[1] / (1 - p->depth[1] * surface);
    double scale = a + (b - a) * p->fraction;
    ArpinoGridPoint point = {p->cx + dx * scale, p->cy + dy * scale, scale};
    return point;
}

#define ARPINO_LINE_STEPS 32
#define ARPINO_CORNER_STEPS 8
#define ARPINO_BORDER_POINTS (4 * (ARPINO_LINE_STEPS + ARPINO_CORNER_STEPS))

static inline void arpino_project_line(const ArpinoProjection *p, ArpinoGridPoint *path,
                                        double x, double y, double x2, double y2) {
    for (int i = 0; i <= ARPINO_LINE_STEPS; ++i) {
        double s = (double)i / ARPINO_LINE_STEPS;
        path[i] = arpino_project(p, x + (x2 - x) * s, y + (y2 - y) * s);
    }
}

/* Clockwise from the top. Each corner replaces the last vertex of its
   straight segment. Close the last segment in the native path renderer. */
static inline void arpino_project_border(const ArpinoProjection *p, ArpinoGridPoint *path,
                                          double x, double y, double w, double h, double radius) {
    const double halfPi = 1.5707963267948966;
    double r = fmax(0, fmin(radius, fmin(w, h) / 2));
    double cx[4] = {x + w - r, x + w - r, x + r, x + r};
    double cy[4] = {y + r, y + h - r, y + h - r, y + r};
    for (int i = 0; i < 4; ++i) {
        double begin = (i - 1) * halfPi;
        double dx = r * cos(begin), dy = r * sin(begin);
        int prior = (i + 3) % 4;
        arpino_project_line(p, path, cx[prior] + dx, cy[prior] + dy, cx[i] + dx, cy[i] + dy);
        path += ARPINO_LINE_STEPS;
        for (int j = 0; j < ARPINO_CORNER_STEPS; ++j) {
            double angle = begin + j * halfPi / ARPINO_CORNER_STEPS;
            *path++ = arpino_project(p, cx[i] + r * cos(angle), cy[i] + r * sin(angle));
        }
    }
}
#endif
