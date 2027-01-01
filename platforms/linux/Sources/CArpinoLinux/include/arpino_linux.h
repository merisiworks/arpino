#ifndef ARPINO_LINUX_H
#define ARPINO_LINUX_H

/* Flat C interface to the kernel, Wayland and D-Bus. No decision is made
   behind it. Unless noted, functions return 0 or a count on success and a
   negative errno on failure. */

#include <stddef.h>
#include <stdint.h>

/* ---- Clock ----------------------------------------------------------- */

/* CLOCK_MONOTONIC. The one clock of the app; key events are stamped by it. */
uint64_t arpino_now(void);
/* poll with a wait in nanoseconds; UINT64_MAX: for as long as it takes. */
struct pollfd;
int arpino_poll(struct pollfd *descriptors, int count, uint64_t wait);

/* ---- Input devices (evdev) ------------------------------------------- */

#define ARPINO_KEY_BYTES 96

typedef struct {
    char name[128];
    char phys[128];
    uint8_t keys[ARPINO_KEY_BYTES]; /* bit per key code */
    uint8_t rel[2];
    uint8_t abs[8];
} ArpinoDeviceInfo;

typedef struct {
    uint16_t type;
    uint16_t code;
    int32_t value;
    uint64_t ns;
} ArpinoInputEvent;

/* Opens without taking anything, and sets the event clock. Never blocks. */
int arpino_input_open(const char *path);
/* 0 once the device that was opened is gone, even if another one has its
   number by now, or once this process may not use it any more. */
int arpino_input_is_there(int fd);
int arpino_input_describe(int fd, ArpinoDeviceInfo *info);
/* Asks the kernel to queue only keys (keyboard) or only buttons and wheels
   (pointer), so mouse movement never wakes Arpino. */
int arpino_input_filter(int fd, int pointer);
int arpino_input_is_wheel(uint16_t code);
/* Number of events, 0 when none waits. */
int arpino_input_read(int fd, ArpinoInputEvent *events, int max);
int arpino_input_grab(int fd, int grab);
/* Ends all use of the device through this open file, whichever descriptor it
   is reached by, and gives back a grab. Closing them all does the same. */
int arpino_input_revoke(int fd);

/* Opens the same device once more, only to ask for its state. */
int arpino_input_open_state(int fd);
/* And once more, to read the keys as any other program gets them: nothing
   while another descriptor has the grab. */
int arpino_input_open_view(int fd);
/* Keys down now, a bit per code. The kernel throws away the key events that
   wait on the very descriptor this is asked on. So: on the state descriptor to
   look without losing anything; on the reading one, on purpose, to start
   afresh, because emptying and reading are then one step. */
int arpino_input_held(int fd, uint8_t keys[ARPINO_KEY_BYTES]);
/* Presses and releases a key on the device itself, as seen by whoever reads
   it. For a key the desktop saw go down and nobody told it came up: the press
   is one it already knows, so only the release counts. */
int arpino_input_complete_release(int fd, uint16_t code);

/* ---- Arpino's own devices (uinput) ----------------------------------- */

/* The device disappears, with every key and button released, when the file
   descriptor closes, so also when the process dies. */
int arpino_uinput_keyboard(const char *name, const char *phys, const uint16_t *codes, int count);
int arpino_uinput_pointer(const char *name, const char *phys, int allow_shift);
/* Writes the events as they are; the caller adds the synchronisation events. */
int arpino_uinput_write(int fd, const ArpinoInputEvent *events, int count);
/* Removes the device now, through any descriptor of it. */
int arpino_uinput_destroy(int fd);
int arpino_duplicate(int fd);
/* The number stays taken but leads to /dev/null from now on. */
int arpino_disconnect(int fd);
/* "/dev/input/eventN" of a device made here. */
int arpino_uinput_node(int fd, char *path, size_t size);

/* ---- Drawing --------------------------------------------------------- */

typedef enum {
    ARPINO_DRAW_FILL_RECT = 0,
    ARPINO_DRAW_STROKE_LINE = 1,
    ARPINO_DRAW_FILL_ROUNDED_RECT = 2,
    ARPINO_DRAW_STROKE_ROUNDED_RECT = 3, /* the stroke is centred on the rectangle */
    ARPINO_DRAW_TEXT = 4,
    ARPINO_DRAW_EDGE_GLOW = 5,
    ARPINO_DRAW_SELECTION = 6,
    ARPINO_DRAW_DRAG_ORIGIN = 7,
    ARPINO_DRAW_LOUPE = 8, ARPINO_DRAW_CUTOUT = 9
} ArpinoDrawKind;

typedef struct {
    double x, y, width, height; /* clip to the active viewport */
    double blur, restingOpacity, peakOpacity;
    int32_t transitionMilliseconds, pulseMilliseconds;
} ArpinoSelectionStyle;

/* One Swift `WindowsDrawCommand`, in physical pixels from the output's top
   left. Colours have straight alpha. Alignment: 0 start, 1 centre, 2 end. */
typedef struct {
    int32_t kind;
    double x, y, width, height;
    double x2, y2;
    double r, g, b, a;
    double strokeWidth;
    double cornerRadius;
    double dash[4];
    int32_t dashCount;
    const char *text; /* UTF-8 */
    int32_t monospaced;
    double fontSize;
    int32_t fontWeight;
    int32_t hAlign, vAlign;
    int32_t wraps;
    double minFontSize;
    double textBacking[4]; /* Optional RGBA behind the measured status text. */
    uint32_t glowRGB[4]; /* Clockwise from the top. strokeWidth is the glow depth. */
    ArpinoSelectionStyle selection;
    const uint8_t *sample; /* Borrowed for one paint. BGRx, no row padding. */
    int32_t sampleWidth, sampleHeight;
} ArpinoDrawCommand;

/* Command ranges only apply while constructing the entrance artwork.
   No borrowed buffers, strings or targeting state survive the call. */
typedef struct {
    double depthFraction, perspectiveFraction, peakGlowOpacity;
    int32_t firstLine, firstLabel, end;
} ArpinoGridExpansion;

typedef struct {
    double x, y, width, height, startScale;
    int32_t columns, rows, milliseconds, buckets;
    ArpinoGridExpansion expansion;
} ArpinoGridOpening;

/* Clears `pixels` (premultiplied BGRA, top row first), then draws. */
int arpino_render(const ArpinoDrawCommand *commands, int count, int width, int height,
                  void *pixels, int stride);
/* Loads the fonts, so that the first grid is not the slow one. */
void arpino_render_warm_up(void);
int arpino_write_png(const char *path, void *pixels, int width, int height, int stride);

/* ---- Wayland --------------------------------------------------------- */

/* No picture is wider or higher; cairo's own limit. */
#define ARPINO_MAX_SIDE 32767

/* The size of the picture for a surface, in pixels and bytes. Fails for sizes
   and scales that no real screen has or that a buffer cannot hold. */
int arpino_buffer_size(uint32_t surfaceWidth, uint32_t surfaceHeight, double scale,
                       int32_t *width, int32_t *height, int32_t *stride, int32_t *bytes);

typedef struct ArpinoDisplay ArpinoDisplay;
/* A separate Wayland connection with no surfaces. One per range click. */
typedef struct ArpinoShiftProbe ArpinoShiftProbe;
ArpinoShiftProbe *arpino_shift_open(void);
int arpino_shift_check(ArpinoShiftProbe *probe, int pressed, int wait);
void arpino_shift_close(ArpinoShiftProbe *probe);

typedef struct {
    char name[64];
    int32_t modeWidth, modeHeight, transform;
    int32_t logicalX, logicalY, logicalWidth, logicalHeight;
} ArpinoOutput;

/* Connects and reads the outputs. NULL on failure, with a reason. */
ArpinoDisplay *arpino_display_open(char *reason, size_t size);
void arpino_display_close(ArpinoDisplay *display);
int arpino_display_fd(ArpinoDisplay *display);
/* Reads and handles what has arrived, without waiting. Negative: the
   connection is gone. */
int arpino_display_dispatch(ArpinoDisplay *display);
/* Monotonic microseconds. The finished buffer replaces a stalled animation
   even if KWin has stopped requesting new frames. */
uint64_t arpino_display_animation_deadline(ArpinoDisplay *display);
int arpino_display_outputs(ArpinoDisplay *display, ArpinoOutput *outputs, int max);
/* 1 once after the outputs changed. */
int arpino_display_take_change(ArpinoDisplay *display);
/* Keymap from the Wayland seat. One Unicode scalar or zero for no character. */
int arpino_display_take_keymap_change(ArpinoDisplay *display);
uint32_t arpino_display_keymap_groups(ArpinoDisplay *display);
uint32_t arpino_display_key_symbol(ArpinoDisplay *display, uint32_t group, uint16_t code, int shifted);

/* ---- AT-SPI on a dedicated connection for a single process ----------- */
/* Optional desktop-wide status. Reading it never requests a change. */
int arpino_accessibility_enabled(void);
typedef struct ArpinoAccessibleApp ArpinoAccessibleApp;
typedef void (*ArpinoAccessibleChild)(void *context, const char *path);
ArpinoAccessibleApp *arpino_accessible_open(int32_t pid, uint64_t deadline);
void arpino_accessible_close(ArpinoAccessibleApp *app);
int arpino_accessible_is_gecko(const ArpinoAccessibleApp *app);
void arpino_accessible_deadline(ArpinoAccessibleApp *app, uint64_t deadline);
/* NULL path denotes the application root. Child paths are borrowed. */
int arpino_accessible_children(ArpinoAccessibleApp *app, const char *path, int limit,
                               ArpinoAccessibleChild child, void *context);
int arpino_accessible_facts(ArpinoAccessibleApp *app, const char *path, uint32_t *role, uint64_t *states);
int arpino_accessible_button_name(ArpinoAccessibleApp *app, const char *path, uint32_t expected,
                                  char *buffer, size_t capacity);
int arpino_accessible_bounds(ArpinoAccessibleApp *app, const char *path, int32_t bounds[4]);
int arpino_accessible_hit(ArpinoAccessibleApp *app, const char *window, const char *control,
                          int32_t x, int32_t y, int selectable);

/* Draws on the named output's overlay, creating it if needed, and waits
   until the compositor has it. `scale` is physical pixels per logical unit. */
typedef struct { int32_t x, y, width, height; } ArpinoBlurRegion;
int arpino_overlay_show(ArpinoDisplay *display, const char *output, double scale,
                        const ArpinoDrawCommand *commands, int count, const ArpinoGridOpening *opening,
                        ArpinoBlurRegion blur);
/* Removes every overlay except the named one (NULL: every one) and waits
   until the compositor has done it. 0 only when that is confirmed. */
int arpino_overlay_hide(ArpinoDisplay *display, const char *keep);
int arpino_overlay_count(ArpinoDisplay *display);

typedef struct {
    int32_t bufferWidth, bufferHeight;
    int32_t surfaceWidth, surfaceHeight;
    int32_t preferredScale120; /* what the compositor asks for, 0 if unknown */
    double drawMilliseconds, commitMilliseconds;
    int32_t animationFrames, isOpening, isSelecting, canBlur, requestedBlur;
} ArpinoOverlayFacts;
/* About the last overlay shown. */
void arpino_overlay_facts(ArpinoDisplay *display, ArpinoOverlayFacts *facts);

/* ---- D-Bus: session facts and tray (UI thread) ----------------------- */

typedef struct ArpinoBus ArpinoBus;

typedef enum {
    /* Arpino must stop. value: why, one ArpinoBlocked. Told as soon as it is
       known, before anything else is asked. */
    ARPINO_FACT_BLOCKED = 0,
    /* All was read afresh and nothing newer is known. value: every
       ArpinoBlocked that holds; 0 is the only thing that lets Arpino act. */
    ARPINO_FACT_WHOLE_STATE = 1,
    /* The machine has woken up; a whole state follows. Only this ends
       ARPINO_BLOCKED_SLEEPING, whatever a whole state says. */
    ARPINO_FACT_AWAKE = 2,
    ARPINO_FACT_SHUTTING_DOWN = 4,
    ARPINO_FACT_APPEARANCE_CHANGED = 5,
    ARPINO_FACT_TRAY_ITEM = 6, /* value: the item's id */
    ARPINO_FACT_KEYBOARD_LAYOUT = 7 /* value: the active layout index */
} ArpinoFact;

typedef enum {
    ARPINO_BLOCKED_LOCKED_HINT = 1,
    ARPINO_BLOCKED_SCREEN_SAVER = 2,
    ARPINO_BLOCKED_INACTIVE = 4,
    ARPINO_BLOCKED_SLEEPING = 8,
    ARPINO_BLOCKED_UNKNOWN = 16
} ArpinoBlocked;

typedef void (*ArpinoFactHandler)(void *context, int fact, int value);

/* Connects to the user and system bus, subscribes, and reports the facts as
   they are now through `handler`. Fails when it is not certain which login is
   this desktop, or when its changes cannot be followed. A state that cannot be
   read for the moment is reported as unknown and read again every second. */
int arpino_bus_open(ArpinoBus **bus, ArpinoFactHandler handler, void *context,
                    char *reason, size_t size);
void arpino_bus_close(ArpinoBus *bus);
/* For poll: two descriptors with their event masks, and the time of the next
   timeout on CLOCK_MONOTONIC in microseconds (UINT64_MAX: none). */
int arpino_bus_poll_info(ArpinoBus *bus, int fds[2], int events[2], uint64_t *timeout);
int arpino_bus_process(ArpinoBus *bus);
/* The app has closed its input for sleep; the machine may go down. */
void arpino_bus_sleep_ready(ArpinoBus *bus);
/* Reads the whole state afresh; `arpino_bus_process` then reports it. */
void arpino_bus_read_again(ArpinoBus *bus);

/* Independent of the keyboard listener. A nonempty preferred trigger requests
   an interactive binding. NULL only looks up an existing desktop assignment. */
/* Opt-in display loupe. Each portal request belongs to its own bus
   connection and ends with that connection. All calls are on the UI thread. */
int arpino_portal_peer(void);
typedef struct ArpinoCast ArpinoCast;
typedef struct {
    int32_t x, y, width, height;
    int32_t hasPosition, hasSize;
} ArpinoCastSource;
typedef struct {
    int32_t x, y, width, height; /* physical pixels on the chosen output */
    int32_t displayWidth, displayHeight;
} ArpinoCastRegion;
ArpinoCast *arpino_cast_open(void);
void arpino_cast_close(ArpinoCast *);
int arpino_cast_poll_info(ArpinoCast *, int *fd, int *events, int *video, uint64_t *deadline);
/* 0 while choosing, 1 when the display is known, negative on loss or cancellation. */
int arpino_cast_process(ArpinoCast *, ArpinoCastSource *);
/* NULL stops streaming and erases the crop. */
int arpino_cast_select(ArpinoCast *, const ArpinoCastRegion *);
/* Borrowed BGRx crop until the next call, or NULL. Time is CLOCK_MONOTONIC in ns. */
const uint8_t *arpino_cast_pixels(ArpinoCast *, uint64_t *when);

typedef struct ArpinoPause ArpinoPause;
ArpinoPause *arpino_pause_open(const char *preferred);
void arpino_pause_close(ArpinoPause *pause);
int arpino_pause_poll_info(ArpinoPause *pause, int *fd, int *events, uint64_t *deadline);
/* 1 for a fresh press, 0 otherwise, negative on failure. The returned string
   belongs to the session. It is empty until the portal confirms a binding. */
int arpino_pause_process(ArpinoPause *pause, const char **description);

typedef struct {
    int32_t id; /* 0: a separator */
    const char *title;
    int32_t enabled;
} ArpinoTrayItem;

typedef struct {
    int32_t darkInk;
    int32_t solidDots; /* Pointer Actions live, independent of the warning badge */
    int32_t attention;
} ArpinoTrayIcon;

int arpino_tray_set(ArpinoBus *bus, const char *tooltip, ArpinoTrayIcon icon,
                    const ArpinoTrayItem *items, int count);

/* One desktop notification, for when Arpino cannot start and there is no tray
   icon to say so. */
int arpino_notify(const char *title, const char *text);

/* ---- D-Bus: cursor position (its own thread) ------------------------- */

typedef struct ArpinoCursorLink ArpinoCursorLink;

/* A small script in the compositor answers questions about the pointer, one at
   a time. `handler` gets each answer with the number of its question, on the
   thread that calls `arpino_cursor_process`. The position was read after the
   question arrived there. */
typedef void (*ArpinoCursorHandler)(void *context, int number, int x, int y);
/* A frame reply, or a revoked observation ID when frame is NULL. */
typedef void (*ArpinoWindowHandler)(void *context, int number, const char *frame);
/* A new app has focus. The target question number is zero for an unrelated window. */
typedef void (*ArpinoFrontAppHandler)(void *context, int target);
int arpino_cursor_open(ArpinoCursorLink **link, ArpinoCursorHandler handler,
                       ArpinoWindowHandler window, ArpinoFrontAppHandler frontApp,
                       const char *script, void *context, char *reason, size_t size);
void arpino_cursor_close(ArpinoCursorLink *link);
int arpino_cursor_poll_info(ArpinoCursorLink *link, int *fd, int *events, uint64_t *timeout);
int arpino_cursor_process(ArpinoCursorLink *link);
/* Loads or unloads the script. While unloaded, nothing runs in the compositor. */
int arpino_cursor_start(ArpinoCursorLink *link);
int arpino_cursor_stop(ArpinoCursorLink *link);
int arpino_cursor_is_running(ArpinoCursorLink *link);
/* Waits until KWin has all these input devices of Arpino's ("/dev/input/
   eventN") open and lets them be used, for `usec` in all, however slow the bus
   or KWin is. 0, or minus the error. */
int arpino_kwin_has_opened(const char *const *nodes, int count, uint64_t usec);

/* usec since when the script owes a sign of life, or 0. */
uint64_t arpino_cursor_owes_since(ArpinoCursorLink *link);
int arpino_cursor_can_ask(ArpinoCursorLink *link);
/* Asks where the pointer is now. `number` is above 0. */
int arpino_cursor_ask(ArpinoCursorLink *link, int number);
int arpino_cursor_ask_window(ArpinoCursorLink *link, int number, const char *command);

/* ---- Small system calls Swift does not import ------------------------ */

/* No memory image of this process may ever be written: it could hold what was
   typed. Call before any keyboard is opened. */
int arpino_forbid_dumps(void);

/* A descriptor that wakes a poll. */
int arpino_event_open(void);
void arpino_event_set(int fd);
void arpino_event_clear(int fd);

/* Blocks SIGTERM, SIGINT and SIGHUP for this thread and those it starts, and
   returns a descriptor that reports them. Call before any thread exists. */
int arpino_signal_open(void);
int arpino_signal_take(int fd); /* the signal number, 0 when none waits */

/* Watches one folder. `devices` watches for nodes coming, going and changing
   access; otherwise for files written or moved into place. */
int arpino_watch_open(const char *folder, int devices);
/* Copies up to `max` file names of 256 bytes, and for `devices` whether that
   file has just come. -EOVERFLOW: names were lost.
   -ENOENT: the folder itself is gone. */
int arpino_watch_read(int fd, char *names, int *isNew, int max);

/* Opens a folder in the file manager; returns without waiting. */
int arpino_open_folder(const char *path);

/* Takes an exclusive lock on a file, creating it. The descriptor, or -EWOULDBLOCK
   when another process has it. */
int arpino_lock_file(const char *path);
/* Optional second-launch request. The only operation is to show the guide.
   The owner gets one nonblocking descriptor per verified request. */
int arpino_reopen_listen(void);
int arpino_reopen_take(int listener);
int arpino_reopen_guide(void);

#endif
