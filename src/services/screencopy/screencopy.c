#define _GNU_SOURCE
#include "screencopy.h"

#include <glib.h>
#include <gdk/wayland/gdkwayland.h>
#include <wayland-client.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <linux/memfd.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <png.h>

#include "../wayland/generated/wlr-screencopy-unstable-v1-client-protocol.h"
#include "output.h"

#define MAX_CAPTURES 8

typedef struct {
    uint32_t request_id;
    struct zwlr_screencopy_frame_v1 *frame;

    // Populated by the 'buffer' event (SHM params)
    uint32_t format;
    uint32_t width;
    uint32_t height;
    uint32_t stride;

    // SHM buffer resources (allocated in buffer_done)
    int              fd;
    size_t           size;
    void            *data;
    struct wl_buffer *buf;

    // Populated by the 'flags' event
    bool y_invert;

    char path[512];
    bool in_use;
} CaptureCtx;

static struct {
    struct zwlr_screencopy_manager_v1 *manager;
    struct wl_shm                     *shm;
    CaptureCtx                         captures[MAX_CAPTURES];
    uint32_t                            next_id;
} g_sc;

// ---------------------------------------------------------------------------
// Cleanup
// ---------------------------------------------------------------------------

static void capture_cleanup(CaptureCtx *ctx) {
    if (ctx->buf)  { wl_buffer_destroy(ctx->buf);      ctx->buf  = NULL; }
    if (ctx->data && ctx->data != MAP_FAILED) {
        munmap(ctx->data, ctx->size);
        ctx->data = NULL;
    }
    if (ctx->fd >= 0) { close(ctx->fd); ctx->fd = -1; }
    if (ctx->frame)   { zwlr_screencopy_frame_v1_destroy(ctx->frame); ctx->frame = NULL; }
    ctx->in_use = false;
}

// ---------------------------------------------------------------------------
// PNG encoding (libpng, BGRA → RGBA row conversion)
// ---------------------------------------------------------------------------

static bool encode_png(const char *path, const void *data,
                        uint32_t width, uint32_t height,
                        uint32_t stride, bool y_invert) {
    FILE *fp = fopen(path, "wb");
    if (!fp) {
        g_warning("[screencopy] cannot open %s: %m", path);
        return false;
    }

    png_structp png = png_create_write_struct(PNG_LIBPNG_VER_STRING, NULL, NULL, NULL);
    if (!png) { fclose(fp); return false; }

    png_infop info = png_create_info_struct(png);
    if (!info) { png_destroy_write_struct(&png, NULL); fclose(fp); return false; }

    if (setjmp(png_jmpbuf(png))) {
        png_destroy_write_struct(&png, &info);
        fclose(fp);
        return false;
    }

    png_init_io(png, fp);
    png_set_IHDR(png, info, width, height, 8,
                 PNG_COLOR_TYPE_RGB_ALPHA,
                 PNG_INTERLACE_NONE,
                 PNG_COMPRESSION_TYPE_DEFAULT,
                 PNG_FILTER_TYPE_DEFAULT);
    png_write_info(png, info);

    // BGRA (ARGB8888 in LE memory) → RGBA per row.
    uint8_t *row = malloc(width * 4);
    if (!row) {
        png_destroy_write_struct(&png, &info);
        fclose(fp);
        return false;
    }

    for (uint32_t r = 0; r < height; r++) {
        uint32_t src_row = y_invert ? (height - 1 - r) : r;
        const uint8_t *src = (const uint8_t *)data + (size_t)src_row * stride;
        for (uint32_t col = 0; col < width; col++) {
            row[col * 4 + 0] = src[col * 4 + 2]; // R
            row[col * 4 + 1] = src[col * 4 + 1]; // G
            row[col * 4 + 2] = src[col * 4 + 0]; // B
            row[col * 4 + 3] = src[col * 4 + 3]; // A
        }
        png_write_row(png, row);
    }

    free(row);
    png_write_end(png, NULL);
    png_destroy_write_struct(&png, &info);
    fclose(fp);
    return true;
}

// ---------------------------------------------------------------------------
// Frame listener callbacks
// ---------------------------------------------------------------------------

static void frame_buffer(void *data, struct zwlr_screencopy_frame_v1 *frame,
                          uint32_t format, uint32_t width, uint32_t height, uint32_t stride) {
    (void)frame;
    CaptureCtx *ctx = data;
    if (ctx->width == 0) {  // accept the first (SHM) 'buffer' event
        ctx->format = format;
        ctx->width  = width;
        ctx->height = height;
        ctx->stride = stride;
    }
}

static void frame_flags(void *data, struct zwlr_screencopy_frame_v1 *frame, uint32_t flags) {
    (void)frame;
    CaptureCtx *ctx = data;
    ctx->y_invert = (flags & ZWLR_SCREENCOPY_FRAME_V1_FLAGS_Y_INVERT) != 0;
}

static void frame_ready(void *data, struct zwlr_screencopy_frame_v1 *frame,
                         uint32_t tv_sec_hi, uint32_t tv_sec_lo, uint32_t tv_nsec) {
    (void)frame; (void)tv_sec_hi; (void)tv_sec_lo; (void)tv_nsec;
    CaptureCtx *ctx = data;

    bool ok = encode_png(ctx->path, ctx->data, ctx->width, ctx->height,
                          ctx->stride, ctx->y_invert);
    if (!ok)
        g_warning("[screencopy] PNG encode failed (request %u)", ctx->request_id);

    uint32_t req_id = ctx->request_id;
    char path_copy[512];
    strncpy(path_copy, ctx->path, sizeof(path_copy) - 1);
    path_copy[sizeof(path_copy) - 1] = '\0';

    capture_cleanup(ctx);
    zig_screencopy_on_done(req_id, ok, ok ? path_copy : NULL);
}

static void frame_failed(void *data, struct zwlr_screencopy_frame_v1 *frame) {
    (void)frame;
    CaptureCtx *ctx = data;
    g_warning("[screencopy] capture failed (request %u)", ctx->request_id);
    uint32_t req_id = ctx->request_id;
    capture_cleanup(ctx);
    zig_screencopy_on_done(req_id, false, NULL);
}

static void frame_damage(void *data, struct zwlr_screencopy_frame_v1 *frame,
                          uint32_t x, uint32_t y, uint32_t w, uint32_t h) {
    (void)data; (void)frame; (void)x; (void)y; (void)w; (void)h;
}

static void frame_linux_dmabuf(void *data, struct zwlr_screencopy_frame_v1 *frame,
                                 uint32_t format, uint32_t width, uint32_t height) {
    (void)data; (void)frame; (void)format; (void)width; (void)height;
    // Ignore DMABUF buffer offers — SHM path only.
}

static void frame_buffer_done(void *data, struct zwlr_screencopy_frame_v1 *frame) {
    CaptureCtx *ctx = data;

    if (ctx->width == 0 || ctx->height == 0 || ctx->stride == 0) {
        g_warning("[screencopy] buffer_done with no SHM params (request %u)", ctx->request_id);
        uint32_t req_id = ctx->request_id;
        capture_cleanup(ctx);
        zig_screencopy_on_done(req_id, false, NULL);
        return;
    }

    ctx->size = (size_t)ctx->stride * ctx->height;
    ctx->fd   = (int)syscall(SYS_memfd_create, "screencopy", MFD_CLOEXEC);
    if (ctx->fd < 0) {
        g_warning("[screencopy] memfd_create failed: %m");
        goto fail;
    }
    if (ftruncate(ctx->fd, (off_t)ctx->size) < 0) {
        g_warning("[screencopy] ftruncate failed: %m");
        goto fail;
    }
    ctx->data = mmap(NULL, ctx->size, PROT_READ | PROT_WRITE, MAP_SHARED, ctx->fd, 0);
    if (ctx->data == MAP_FAILED) {
        ctx->data = NULL;
        g_warning("[screencopy] mmap failed: %m");
        goto fail;
    }

    {
        struct wl_shm_pool *pool = wl_shm_create_pool(g_sc.shm, ctx->fd, (int32_t)ctx->size);
        if (!pool) {
            g_warning("[screencopy] wl_shm_create_pool failed");
            goto fail;
        }
        ctx->buf = wl_shm_pool_create_buffer(pool, 0,
                                              (int32_t)ctx->width,
                                              (int32_t)ctx->height,
                                              (int32_t)ctx->stride,
                                              ctx->format);
        wl_shm_pool_destroy(pool);
        if (!ctx->buf) {
            g_warning("[screencopy] wl_shm_pool_create_buffer failed");
            goto fail;
        }
    }

    zwlr_screencopy_frame_v1_copy(frame, ctx->buf);
    return;

fail: {
        uint32_t req_id = ctx->request_id;
        capture_cleanup(ctx);
        zig_screencopy_on_done(req_id, false, NULL);
    }
}

static const struct zwlr_screencopy_frame_v1_listener frame_listener = {
    .buffer       = frame_buffer,
    .flags        = frame_flags,
    .ready        = frame_ready,
    .failed       = frame_failed,
    .damage       = frame_damage,
    .linux_dmabuf = frame_linux_dmabuf,
    .buffer_done  = frame_buffer_done,
};

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

bool shell_screencopy_init(struct zwlr_screencopy_manager_v1 *manager, struct wl_shm *shm) {
    if (!manager || !shm) {
        g_warning("[screencopy] manager or shm is NULL — screencopy unavailable");
        return false;
    }
    g_sc.manager = manager;
    g_sc.shm     = shm;
    g_sc.next_id = 1;
    for (int i = 0; i < MAX_CAPTURES; i++) {
        g_sc.captures[i].in_use = false;
        g_sc.captures[i].fd     = -1;
    }
    g_message("[screencopy] ready");
    return true;
}

uint32_t shell_screencopy_capture(int monitor_id, int overlay_cursor, const char *output_path) {
    if (!g_sc.manager || !g_sc.shm) {
        g_warning("[screencopy] not initialised");
        return 0;
    }

    CaptureCtx *ctx = NULL;
    for (int i = 0; i < MAX_CAPTURES; i++) {
        if (!g_sc.captures[i].in_use) { ctx = &g_sc.captures[i]; break; }
    }
    if (!ctx) {
        g_warning("[screencopy] too many concurrent captures (max %d)", MAX_CAPTURES);
        return 0;
    }

    GdkMonitor *monitor = shell_monitor_for_id(monitor_id);
    if (!monitor) {
        g_warning("[screencopy] no monitor with id %d", monitor_id);
        return 0;
    }
    struct wl_output *wl_output = gdk_wayland_monitor_get_wl_output(monitor);
    if (!wl_output) {
        g_warning("[screencopy] could not get wl_output for monitor %d", monitor_id);
        return 0;
    }

    memset(ctx, 0, sizeof(*ctx));
    ctx->fd         = -1;
    ctx->in_use     = true;
    ctx->request_id = g_sc.next_id++;
    if (g_sc.next_id == 0) g_sc.next_id = 1;
    strncpy(ctx->path, output_path ? output_path : "/tmp/screencopy.png",
            sizeof(ctx->path) - 1);
    ctx->path[sizeof(ctx->path) - 1] = '\0';

    ctx->frame = zwlr_screencopy_manager_v1_capture_output(
        g_sc.manager, overlay_cursor, wl_output);
    if (!ctx->frame) {
        g_warning("[screencopy] capture_output failed");
        ctx->in_use = false;
        return 0;
    }

    zwlr_screencopy_frame_v1_add_listener(ctx->frame, &frame_listener, ctx);
    g_message("[screencopy] capture started (request %u, monitor %d)", ctx->request_id, monitor_id);
    return ctx->request_id;
}

void shell_screencopy_free(void) {
    for (int i = 0; i < MAX_CAPTURES; i++) {
        if (g_sc.captures[i].in_use)
            capture_cleanup(&g_sc.captures[i]);
    }
    g_sc.manager = NULL;
    g_sc.shm     = NULL;
}
