#ifndef ARPINO_LOUPE_H
#define ARPINO_LOUPE_H
#include "arpino_linux.h"

/* A remote is always supplied by the desktop portal. Never connect to an
   unrestricted PipeWire instance or look up a stream by title. */
typedef struct LoupeStream LoupeStream;
LoupeStream *loupe_stream_connect(int fd, uint32_t node, uint64_t serial);
void loupe_stream_destroy(LoupeStream *);
int loupe_stream_fd(LoupeStream *);
int loupe_stream_process(LoupeStream *);
int loupe_stream_select(LoupeStream *, const ArpinoCastRegion *);
const uint8_t *loupe_stream_pixels(LoupeStream *, uint64_t *when);
#endif
