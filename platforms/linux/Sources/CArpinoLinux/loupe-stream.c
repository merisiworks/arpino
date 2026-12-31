#include "Loupe.h"
#include <errno.h>
#include <pipewire/pipewire.h>
#include <spa/param/video/format-utils.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* The stream is inactive unless an eligible cell is on screen. PipeWire
   handles the shared frame. The only allocation here holds the cell and is
   wiped when the view goes away or the display changes. Callbacks run on
   the UI loop, outside the keyboard and pointer paths. */
struct LoupeStream {
    struct pw_loop *loop;
    struct pw_context *context;
    struct pw_core *core;
    struct pw_stream *input;
    struct spa_hook listener;
    struct spa_video_info_raw format;
    ArpinoCastRegion crop;
    int ready, error;
    uint8_t *pixels;
    uint64_t time;
};

static void clear_crop(LoupeStream *s) {
    if (s->pixels) {
        explicit_bzero(s->pixels, (size_t)s->crop.width * s->crop.height * 4);
        free(s->pixels);
        s->pixels = NULL;
    }
    s->time = 0;
    s->crop = (ArpinoCastRegion){0};
}

void loupe_stream_destroy(LoupeStream *s) {
    if (!s) return;
    clear_crop(s);
    if (s->input) {
        spa_hook_remove(&s->listener);
        pw_stream_destroy(s->input);
    }
    if (s->core) pw_core_disconnect(s->core);
    if (s->context) pw_context_destroy(s->context);
    if (s->loop) {
        pw_loop_leave(s->loop);
        pw_loop_destroy(s->loop);
    }
    free(s);
}

static void state_changed(void *data, enum pw_stream_state old, enum pw_stream_state state, const char *reason) {
    (void)old; (void)reason;
    LoupeStream *s = data;
    if (state == PW_STREAM_STATE_PAUSED || state == PW_STREAM_STATE_STREAMING) s->ready = 1;
    else if (state == PW_STREAM_STATE_ERROR || state == PW_STREAM_STATE_UNCONNECTED) s->error = -ENOTCONN;
}

static void format_changed(void *data, uint32_t id, const struct spa_pod *param) {
    LoupeStream *s = data;
    if (id != SPA_PARAM_Format) return;
    s->format = (struct spa_video_info_raw){0};
    if (!param) { s->time = 0; return; }
    if (spa_format_video_raw_parse(param, &s->format) < 0) { s->error = -ENOTSUP; return; }
    /* Only ordinary, linear, CPU-readable buffers. No DMA modifiers. */
    uint8_t pod[512];
    struct spa_pod_builder builder = SPA_POD_BUILDER_INIT(pod, sizeof pod);
    const struct spa_pod *params[] = {
        spa_pod_builder_add_object(&builder, SPA_TYPE_OBJECT_ParamBuffers, SPA_PARAM_Buffers,
            SPA_PARAM_BUFFERS_dataType, SPA_POD_CHOICE_FLAGS_Int((1 << SPA_DATA_MemFd) | (1 << SPA_DATA_MemPtr)))
    };
    if (pw_stream_update_params(s->input, params, 1) < 0) s->error = -ENOTSUP;
}

static int copy_cell(LoupeStream *s, const struct spa_buffer *b) {
    const struct spa_video_info_raw *f = &s->format;
    const ArpinoCastRegion r = s->crop;
    if (!s->pixels || !f->size.width || !b || !b->n_datas || !b->datas) return 0;
    const struct spa_data *d = &b->datas[0];
    const struct spa_chunk *c = d->chunk;
    /* No guess about which monitor, scale or rotation the frame represents. */
    if (f->size.width != (uint32_t)r.displayWidth || f->size.height != (uint32_t)r.displayHeight)
        return -ERANGE;
    if (!d->data || !c || !c->size || c->flags & (SPA_CHUNK_FLAG_EMPTY | SPA_CHUNK_FLAG_CORRUPTED)) return 0;
    if ((d->type != SPA_DATA_MemPtr && d->type != SPA_DATA_MemFd) || c->stride < r.displayWidth * 4
        || c->offset > d->maxsize || c->size > d->maxsize - c->offset
        || (uint64_t)(r.y + r.height - 1) * c->stride + 4u * (r.x + r.width) > c->size) return -EINVAL;
    const int rgb = f->format == SPA_VIDEO_FORMAT_RGBx || f->format == SPA_VIDEO_FORMAT_RGBA;
    if (!rgb && f->format != SPA_VIDEO_FORMAT_BGRx && f->format != SPA_VIDEO_FORMAT_BGRA) return -ENOTSUP;
    uint64_t now = arpino_now();
    if (s->time && now - s->time < 250000000) return 0;
    for (int y = 0; y < r.height; y++) {
        const uint8_t *in = (uint8_t *)d->data + c->offset + (size_t)(r.y + y) * c->stride + 4 * r.x;
        uint8_t *out = s->pixels + (size_t)y * r.width * 4;
        if (!rgb) memcpy(out, in, (size_t)r.width * 4);
        else for (int x = 0; x < r.width; x++) {
            out[4*x] = in[4*x+2]; out[4*x+1] = in[4*x+1]; out[4*x+2] = in[4*x]; out[4*x+3] = 255;
        }
    }
    s->time = now;
    return 0;
}

static void process_frame(void *data) {
    LoupeStream *s = data;
    struct pw_buffer *newest = NULL, *buffer;
    while ((buffer = pw_stream_dequeue_buffer(s->input))) {
        if (newest) pw_stream_queue_buffer(s->input, newest);
        newest = buffer;
    }
    if (newest) {
        if (!s->error) s->error = copy_cell(s, newest->buffer);
        pw_stream_queue_buffer(s->input, newest);
    }
}

static const struct pw_stream_events events = {
    PW_VERSION_STREAM_EVENTS,
    .state_changed = state_changed,
    .param_changed = format_changed,
    .process = process_frame
};

LoupeStream *loupe_stream_connect(int fd, uint32_t node, uint64_t serial) {
    static int initialized = 0;
    if (!initialized) { pw_init(NULL, NULL); initialized = 1; }
    LoupeStream *s = calloc(1, sizeof *s);
    if (!s || !(s->loop = pw_loop_new(NULL))) goto failed;
    pw_loop_enter(s->loop);
    if (!(s->context = pw_context_new(s->loop, NULL, 0))) goto failed;
    s->core = pw_context_connect_fd(s->context, fd, NULL, 0);
    fd = -1; /* The context consumed it, even on failure. */
    if (!s->core) goto failed;
    struct pw_properties *props = pw_properties_new(PW_KEY_MEDIA_TYPE, "Video", PW_KEY_MEDIA_CATEGORY, "Capture",
                                                   PW_KEY_MEDIA_ROLE, "Screen", PW_KEY_APP_NAME, "Arpino", NULL);
    if (!props) goto failed;
    if (serial) pw_properties_setf(props, PW_KEY_TARGET_OBJECT, "%llu", (unsigned long long)serial);
    if (!(s->input = pw_stream_new(s->core, "Arpino loupe", props))) goto failed;
    pw_stream_add_listener(s->input, &s->listener, &events, s);
    uint8_t pod[1024];
    struct spa_pod_builder builder = SPA_POD_BUILDER_INIT(pod, sizeof pod);
    const struct spa_pod *params[] = {
        spa_pod_builder_add_object(&builder, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat,
            SPA_FORMAT_mediaType, SPA_POD_Id(SPA_MEDIA_TYPE_video),
            SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
            SPA_FORMAT_VIDEO_format, SPA_POD_CHOICE_ENUM_Id(5, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRx,
                                                 SPA_VIDEO_FORMAT_BGRA, SPA_VIDEO_FORMAT_RGBx, SPA_VIDEO_FORMAT_RGBA))
    };
    if (pw_stream_connect(s->input, PW_DIRECTION_INPUT, serial ? PW_ID_ANY : node,
                          PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_INACTIVE | PW_STREAM_FLAG_MAP_BUFFERS
                          | PW_STREAM_FLAG_DONT_RECONNECT, params, 1) < 0) goto failed;
    return s;
failed:
    if (fd >= 0) close(fd);
    loupe_stream_destroy(s);
    return NULL;
}

int loupe_stream_fd(LoupeStream *s) { return pw_loop_get_fd(s->loop); }

int loupe_stream_process(LoupeStream *s) {
    int r = pw_loop_iterate(s->loop, 0);
    if (r < 0 && r != -EINTR) return r;
    return s->error ? s->error : s->ready;
}

int loupe_stream_select(LoupeStream *s, const ArpinoCastRegion *r) {
    if (s->pixels) pw_stream_set_active(s->input, false);
    clear_crop(s);
    if (!r) return 0;
    if (!s->ready || s->error || r->x < 0 || r->y < 0 || r->width < 1 || r->height < 1 ||
        r->width > 4096 || r->height > 4096 || r->displayWidth > 32768 || r->displayHeight > 32768 ||
        r->displayWidth < r->width || r->displayHeight < r->height ||
        r->x > r->displayWidth - r->width || r->y > r->displayHeight - r->height) return -ERANGE;
    s->crop = *r;
    s->pixels = calloc((size_t)r->width * r->height, 4);
    if (!s->pixels) return -ENOMEM;
    return pw_stream_set_active(s->input, true);
}

const uint8_t *loupe_stream_pixels(LoupeStream *s, uint64_t *when) {
    if (!s->pixels || !s->time || s->error) return NULL;
    *when = s->time;
    return s->pixels;
}
