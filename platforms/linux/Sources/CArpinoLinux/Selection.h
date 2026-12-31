#ifndef ARPINO_SELECTION_H
#define ARPINO_SELECTION_H

#include "include/arpino_linux.h"
#include <cairo.h>

/* Private to the renderer and the Wayland surface. No Swift-owned strings or
   command arrays survive the call to arpino_prepare_selection. */
typedef struct ArpinoSelection ArpinoSelection;
void arpino_paint_commands(cairo_t *cr, const ArpinoDrawCommand *commands, int count);
void arpino_selection_shadow(cairo_t *cr, const ArpinoDrawCommand *command);
ArpinoSelection *arpino_prepare_selection(const ArpinoDrawCommand *commands, int count,
                                          int marker, int width, int height);
void arpino_draw_selection(cairo_t *cr, const ArpinoSelection *selection, double elapsedMilliseconds);
void arpino_destroy_selection(ArpinoSelection *selection);

#endif
