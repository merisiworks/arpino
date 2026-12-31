#ifndef ARPINO_SELF_TEST_H
#define ARPINO_SELF_TEST_H

/* A window that covers one screen and writes down what the mouse does on it.
   Part of the self-test only; the app does not link it. */

#include <stdint.h>

typedef struct ArpinoTestWindow ArpinoTestWindow;

typedef struct {
    int inside;      /* the pointer is on this window */
    int enters, leaves, moves;
    double x, y;     /* logical units from the window's top left */
    int presses[3], releases[3];   /* left, right, middle */
    double pressX, pressY;         /* of the last press */
    uint64_t lastNs; /* when the last event was read */
    double scrollX, scrollY;
    int notches120;  /* vertical wheel, 120 a notch */
    int width, height;
    int closed;
} ArpinoTestWindowState;

/* On the named screen, above windows and panels, below Arpino's overlay. */
ArpinoTestWindow *arpino_test_window_open(const char *output);
/* Handles what arrives for up to `milliseconds`, at least one round. */
int arpino_test_window_pump(ArpinoTestWindow *window, int milliseconds);
/* Returns 0 once the compositor has answered, so that the state is as of now,
   or -1. */
int arpino_test_window_sync(ArpinoTestWindow *window);
const ArpinoTestWindowState *arpino_test_window_state(ArpinoTestWindow *window);
void arpino_test_window_close(ArpinoTestWindow *window);

#endif
