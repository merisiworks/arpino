#include "Expansion.h"
#include "GridProjection.h"
#include "Selection.h"

#include <stdlib.h>

/* Reuse the glyphs for the life of one opening. Bounds and command counts
   are checked before allocating artwork. Any failure keeps the final grid. */
typedef struct {
    double x, y;
    cairo_surface_t *image;
} Label;

struct ArpinoExpansion {
    ArpinoGridOpening opening;
    ArpinoDrawCommand *paths;
    int pathCount, labelCount;
    ArpinoDrawCommand backdrop, glow;
    cairo_surface_t *front;
    Label labels[];
};

void arpino_destroy_expansion(ArpinoExpansion *art) {
    if (!art) return;
    for (int i = 0; i < art->labelCount; ++i) cairo_surface_destroy(art->labels[i].image);
    cairo_surface_destroy(art->front);
    free(art->paths);
    free(art);
}

/* Cairo retains these drawing operations, not the borrowed command array or
   its strings. In particular the status is not rasterized at every frame. */
static cairo_surface_t *record(const ArpinoDrawCommand *list, int count) {
    cairo_surface_t *image = cairo_recording_surface_create(CAIRO_CONTENT_COLOR_ALPHA, NULL);
    cairo_t *cr = cairo_create(image);
    arpino_paint_commands(cr, list, count);
    cairo_status_t status = cairo_status(cr);
    cairo_destroy(cr);
    if (status == CAIRO_STATUS_SUCCESS) return image;
    cairo_surface_destroy(image);
    return NULL;
}

ArpinoExpansion *arpino_prepare_expansion(const ArpinoDrawCommand *commands, int count,
                                          const ArpinoGridOpening *opening, int width, int height) {
    if (!commands || !arpino_opening_valid(opening, width, height) || !arpino_has_depth(opening)) return NULL;
    const ArpinoGridExpansion *g = &opening->expansion;
    if (g->firstLine < 1 || g->firstLine > 2 || g->firstLine > g->firstLabel ||
        g->firstLabel >= g->end || g->end > count || count - g->end > 64) return NULL;
    int paths = g->firstLabel - g->firstLine, items = g->end - g->firstLabel;
    if (paths > 132 || items % 3 || items > 3 * 256) return NULL;
    ArpinoExpansion *art = calloc(1, sizeof(*art) + sizeof(Label) * (items / 3));
    if (!art) return NULL;
    art->opening = *opening;
    art->pathCount = paths;
    if (paths > 0) {
        art->paths = calloc(paths, sizeof(*art->paths));
        if (!art->paths) goto fail;
        for (int i = 0; i < paths; ++i) {
            const ArpinoDrawCommand *c = &commands[g->firstLine + i];
            if (c->kind != ARPINO_DRAW_STROKE_LINE && c->kind != ARPINO_DRAW_STROKE_ROUNDED_RECT) goto fail;
            art->paths[i] = *c;
            art->paths[i].text = NULL;
        }
    }

    size_t remaining = 16 * 1024 * 1024;
    for (int i = g->firstLabel; i < g->end; i += 3) {
        const ArpinoDrawCommand *c = &commands[i];
        if ((c[0].kind != ARPINO_DRAW_FILL_ROUNDED_RECT && c[0].kind != ARPINO_DRAW_FILL_RECT) ||
            c[1].kind != ARPINO_DRAW_STROKE_ROUNDED_RECT || c[2].kind != ARPINO_DRAW_TEXT ||
            !(c->width > 0 && c->width <= 2048 && c->height > 0 && c->height <= 2048)) goto fail;
        int w = (int)ceil(c->width) + 2, h = (int)ceil(c->height) + 2;
        size_t bytes = (size_t)w * h * 4;
        if (bytes > remaining) goto fail;
        remaining -= bytes;
        Label *label = &art->labels[art->labelCount++];
        label->x = c->x + c->width / 2;
        label->y = c->y + c->height / 2;
        label->image = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
        cairo_t *cr = cairo_create(label->image);
        cairo_translate(cr, 1 - c->x, 1 - c->y);
        arpino_paint_commands(cr, c, 3);
        cairo_status_t status = cairo_status(cr);
        cairo_destroy(cr);
        if (status != CAIRO_STATUS_SUCCESS) goto fail;
    }
    if (commands[0].kind != ARPINO_DRAW_FILL_RECT && commands[0].kind != ARPINO_DRAW_FILL_ROUNDED_RECT) goto fail;
    art->backdrop = commands[0];
    art->backdrop.text = NULL;
    if (g->firstLine == 2) {
        if (commands[1].kind != ARPINO_DRAW_EDGE_GLOW) goto fail;
        art->glow = commands[1];
        art->glow.text = NULL;
    }
    art->front = record(commands + g->end, count - g->end);
    if (art->front) return art;
fail:
    arpino_destroy_expansion(art);
    return NULL;
}

static void draw_path(cairo_t *cr, const ArpinoProjection *p, const ArpinoDrawCommand *c) {
    ArpinoGridPoint path[ARPINO_BORDER_POINTS];
    int border = c->kind == ARPINO_DRAW_STROKE_ROUNDED_RECT;
    if (border) arpino_project_border(p, path, c->x, c->y, c->width, c->height, c->cornerRadius);
    else arpino_project_line(p, path, c->x, c->y, c->x2, c->y2);
    int count = border ? ARPINO_BORDER_POINTS : ARPINO_LINE_STEPS + 1;
    cairo_set_source_rgba(cr, c->r, c->g, c->b, c->a);
    cairo_set_line_width(cr, c->strokeWidth);
    if (c->dashCount > 0) cairo_set_dash(cr, c->dash, c->dashCount > 4 ? 4 : c->dashCount, 0);
    cairo_move_to(cr, path[0].x, path[0].y);
    for (int i = 1; i < count; ++i) cairo_line_to(cr, path[i].x, path[i].y);
    if (border) cairo_close_path(cr);
    cairo_stroke(cr);
    cairo_set_dash(cr, NULL, 0, 0);
}

/* Sample the rainbow once per short border segment. The neighbouring
   bands share vertices even at the corners, so no part of the glow stays
   behind at the screen edge while the grid expands. */
static void draw_glow(cairo_t *cr, const ArpinoProjection *p, const ArpinoDrawCommand *c, double level) {
    if (!(level > 0 && c->strokeWidth > 0)) return;
    ArpinoGridPoint bands[2][ARPINO_BORDER_POINTS];
    double colors[ARPINO_BORDER_POINTS][3];
    arpino_project_border(p, bands[0], c->x, c->y, c->width, c->height, c->cornerRadius);
    for (int i = 0; i < ARPINO_BORDER_POINTS; ++i) {
        const ArpinoGridPoint a = bands[0][i], b = bands[0][(i + 1) % ARPINO_BORDER_POINTS];
        double angle = atan2((a.y + b.y) / 2 - p->cy, (a.x + b.x) / 2 - p->cx);
        double position = angle / (2 * 3.141592653589793) + 0.25;
        position = (position - floor(position)) * 4;
        int index = (int)position;
        double mix = position - index;
        for (int j = 0; j < 3; ++j) {
            int shift = 16 - 8 * j;
            double start = (c->glowRGB[index % 4] >> shift) & 255;
            double end = (c->glowRGB[(index + 1) % 4] >> shift) & 255;
            colors[i][j] = (start + mix * (end - start)) / 255;
        }
    }
    cairo_save(cr);
    // Disjoint subpixel polygons must not blend with one another.
    cairo_set_antialias(cr, CAIRO_ANTIALIAS_NONE);
    int count = (int)ceil(fmin(c->strokeWidth, 16));
    for (int k = 0; k < count; ++k) {
        ArpinoGridPoint *outer = bands[k % 2], *inner = bands[(k + 1) % 2];
        double d = c->strokeWidth * (k + 1) / count;
        arpino_project_border(p, inner, c->x + d, c->y + d, c->width - 2 * d, c->height - 2 * d, c->cornerRadius - d);
        double alpha = level * arpino_glow_fade((k + 0.5) / count);
        for (int i = 0; i < ARPINO_BORDER_POINTS; ++i) {
            int j = (i + 1) % ARPINO_BORDER_POINTS;
            cairo_set_source_rgba(cr, colors[i][0], colors[i][1], colors[i][2], alpha);
            cairo_move_to(cr, outer[i].x, outer[i].y);
            cairo_line_to(cr, outer[j].x, outer[j].y);
            cairo_line_to(cr, inner[j].x, inner[j].y);
            cairo_line_to(cr, inner[i].x, inner[i].y);
            cairo_close_path(cr);
            cairo_fill(cr);
        }
    }
    cairo_restore(cr);
}

void arpino_draw_expansion(cairo_t *cr, const ArpinoExpansion *art, double time) {
    ArpinoProjection p = arpino_projection(&art->opening, time);
    cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR);
    cairo_paint(cr);
    cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
    arpino_paint_commands(cr, &art->backdrop, 1);
    draw_glow(cr, &p, &art->glow, arpino_bloom(time, art->opening.expansion.peakGlowOpacity, art->glow.a));
    cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
    for (int i = 0; i < art->pathCount; ++i) draw_path(cr, &p, &art->paths[i]);
    for (int i = 0; i < art->labelCount; ++i) {
        const Label *label = &art->labels[i];
        int w = cairo_image_surface_get_width(label->image), h = cairo_image_surface_get_height(label->image);
        ArpinoGridPoint point = arpino_project(&p, label->x, label->y);
        cairo_save(cr);
        cairo_translate(cr, point.x, point.y);
        cairo_scale(cr, point.scale, point.scale);
        cairo_translate(cr, -w / 2.0, -h / 2.0);
        cairo_set_source_surface(cr, label->image, 0, 0);
        cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BILINEAR);
        cairo_rectangle(cr, 0, 0, w, h);
        cairo_fill(cr);
        cairo_restore(cr);
    }
    cairo_set_source_surface(cr, art->front, 0, 0);
    cairo_paint(cr);
}
