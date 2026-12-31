#ifndef ARPINO_EXPANSION_H
#define ARPINO_EXPANSION_H

#include "include/arpino_linux.h"
#include <cairo.h>

typedef struct ArpinoExpansion ArpinoExpansion;
ArpinoExpansion *arpino_prepare_expansion(const ArpinoDrawCommand *commands, int count,
                                          const ArpinoGridOpening *opening, int width, int height);
void arpino_draw_expansion(cairo_t *cr, const ArpinoExpansion *art, double time);
void arpino_destroy_expansion(ArpinoExpansion *art);
#endif
