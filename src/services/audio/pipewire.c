// spa/utils/string.h uses locale_t (POSIX.1-2008); strdup likewise.
#define _POSIX_C_SOURCE 200809L

// PipeWire audio service implementation.
// Runs PipeWire on a pw_thread_loop; all user callbacks are marshalled to
// the GLib main loop via shell_schedule_idle before firing.

#include <pipewire/pipewire.h>
#include <pipewire/extensions/metadata.h>
#include <spa/param/audio/raw.h>
#include <spa/param/props.h>
#include <spa/pod/builder.h>
#include <spa/pod/iter.h>
#include <spa/utils/keys.h>

#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#include "shell.h"
#include "pipewire.h"

// ---------------------------------------------------------------------------
// Internal types
// ---------------------------------------------------------------------------

typedef struct AudioNode AudioNode;
struct AudioNode {
    uint32_t id;
    char    *name;
    char    *nick;
    int      is_sink;
    int      is_stream;
    float    volume;
    int      muted;
    uint32_t n_channels;

    struct pw_node *proxy;
    struct spa_hook proxy_listener;

    ShellAudioCtx *ctx;
    AudioNode     *next;
};

struct ShellAudioCtx {
    struct pw_thread_loop *loop;
    struct pw_context     *context;
    struct pw_core        *core;
    struct spa_hook        core_listener;
    struct pw_registry    *registry;
    struct spa_hook        registry_listener;
    struct pw_metadata    *metadata;
    struct spa_hook        metadata_listener;

    AudioNode *nodes;
    char      *default_sink;
    char      *default_source;

    ShellAudioNodeFn        on_node_update;
    ShellAudioNodeRemovedFn on_node_removed;
    ShellAudioDefaultFn     on_default_changed;
    void                   *user;
};

// ---------------------------------------------------------------------------
// Idle event structs (heap-allocated; freed by the idle callback)
// ---------------------------------------------------------------------------

typedef struct {
    ShellAudioCtx *ctx;
    uint32_t       id;
    char          *name;
    char          *nick;
    int            is_sink;
    int            is_stream;
    float          volume;
    int            muted;
} NodeUpdateEvent;

typedef struct {
    ShellAudioCtx *ctx;
    uint32_t       id;
} NodeRemovedEvent;

typedef struct {
    ShellAudioCtx *ctx;
    char          *sink_name;
    char          *source_name;
} DefaultChangedEvent;

// ---------------------------------------------------------------------------
// GLib idle callbacks (fire on GLib main loop thread)
// ---------------------------------------------------------------------------

static void idle_node_update(void *data) {
    NodeUpdateEvent *ev = data;
    ev->ctx->on_node_update(
        ev->id, ev->name, ev->nick,
        ev->is_sink, ev->is_stream,
        ev->volume, ev->muted,
        ev->ctx->user
    );
    free(ev->name);
    free(ev->nick);
    free(ev);
}

static void idle_node_removed(void *data) {
    NodeRemovedEvent *ev = data;
    ev->ctx->on_node_removed(ev->id, ev->ctx->user);
    free(ev);
}

static void idle_default_changed(void *data) {
    DefaultChangedEvent *ev = data;
    ev->ctx->on_default_changed(ev->sink_name, ev->source_name, ev->ctx->user);
    free(ev->sink_name);
    free(ev->source_name);
    free(ev);
}

// ---------------------------------------------------------------------------
// Helpers: schedule events from the PW thread to the GLib main loop
// ---------------------------------------------------------------------------

static void schedule_node_update(AudioNode *node) {
    NodeUpdateEvent *ev = calloc(1, sizeof(*ev));
    if (!ev) return;
    ev->ctx       = node->ctx;
    ev->id        = node->id;
    ev->name      = strdup(node->name ? node->name : "");
    ev->nick      = strdup(node->nick  ? node->nick  : "");
    ev->is_sink   = node->is_sink;
    ev->is_stream = node->is_stream;
    ev->volume    = node->volume;
    ev->muted     = node->muted;
    shell_schedule_idle((shell_idle_fn)idle_node_update, ev);
}

static void schedule_default_changed(ShellAudioCtx *ctx) {
    DefaultChangedEvent *ev = calloc(1, sizeof(*ev));
    if (!ev) return;
    ev->ctx         = ctx;
    ev->sink_name   = ctx->default_sink   ? strdup(ctx->default_sink)   : NULL;
    ev->source_name = ctx->default_source ? strdup(ctx->default_source) : NULL;
    shell_schedule_idle((shell_idle_fn)idle_default_changed, ev);
}

// ---------------------------------------------------------------------------
// SPA pod helpers
// ---------------------------------------------------------------------------

// Extract max(channelVolumes) and mute from an SPA_PARAM_Props pod.
// Returns 1 if either value was updated, 0 otherwise.
static int parse_props(const struct spa_pod *param, float *vol_out, int *muted_out, uint32_t *n_ch_out) {
    if (!param || SPA_POD_TYPE(param) != SPA_TYPE_Object) return 0;

    const struct spa_pod_object *obj = (const struct spa_pod_object *)param;
    const struct spa_pod_prop *prop;
    int updated = 0;

    SPA_POD_OBJECT_FOREACH(obj, prop) {
        if (prop->key == SPA_PROP_channelVolumes) {
            float vols[SPA_AUDIO_MAX_CHANNELS];
            uint32_t n = spa_pod_copy_array(&prop->value, SPA_TYPE_Float,
                                            vols, SPA_AUDIO_MAX_CHANNELS);
            if (n > 0) {
                float max_vol = 0.0f;
                for (uint32_t i = 0; i < n; i++)
                    if (vols[i] > max_vol) max_vol = vols[i];
                *vol_out  = max_vol;
                *n_ch_out = n;
                updated = 1;
            }
        } else if (prop->key == SPA_PROP_mute) {
            bool m;
            if (spa_pod_get_bool(&prop->value, &m) == 0) {
                *muted_out = m ? 1 : 0;
                updated = 1;
            }
        }
    }
    return updated;
}

// Build a set-volume SPA pod into buffer[buf_size].
static struct spa_pod *build_volume_pod(uint8_t *buffer, size_t buf_size,
                                        float volume, uint32_t n_channels) {
    float vols[SPA_AUDIO_MAX_CHANNELS];
    n_channels = SPA_MIN(n_channels, SPA_AUDIO_MAX_CHANNELS);
    if (n_channels == 0) n_channels = 2;
    for (uint32_t i = 0; i < n_channels; i++) vols[i] = volume;

    struct spa_pod_builder b;
    spa_pod_builder_init(&b, buffer, buf_size);
    return spa_pod_builder_add_object(&b,
        SPA_TYPE_OBJECT_Props, SPA_PARAM_Props,
        SPA_PROP_channelVolumes, SPA_POD_Array(sizeof(float), SPA_TYPE_Float, n_channels, vols),
        0);
}

// Build a set-mute SPA pod into buffer[buf_size].
static struct spa_pod *build_mute_pod(uint8_t *buffer, size_t buf_size, int muted) {
    struct spa_pod_builder b;
    spa_pod_builder_init(&b, buffer, buf_size);
    return spa_pod_builder_add_object(&b,
        SPA_TYPE_OBJECT_Props, SPA_PARAM_Props,
        SPA_PROP_mute, SPA_POD_Bool(muted ? 1 : 0),
        0);
}

// ---------------------------------------------------------------------------
// Parse default metadata value: {"name":"<node-name>"}
// Returns a strdup'd name or NULL.
// ---------------------------------------------------------------------------
static char *parse_default_name(const char *json) {
    if (!json) return NULL;
    const char *p = strstr(json, "\"name\"");
    if (!p) return NULL;
    p += 6; // skip "name"
    while (*p == ' ' || *p == ':') p++;
    if (*p != '"') return NULL;
    p++;
    const char *end = strchr(p, '"');
    if (!end) return NULL;
    size_t len = (size_t)(end - p);
    char *out = malloc(len + 1);
    if (!out) return NULL;
    memcpy(out, p, len);
    out[len] = '\0';
    return out;
}

// ---------------------------------------------------------------------------
// PipeWire node proxy events
// ---------------------------------------------------------------------------

static void on_node_param(void *data, int seq,
                          uint32_t id, uint32_t index, uint32_t next,
                          const struct spa_pod *param) {
    (void)seq; (void)index; (void)next;
    if (id != SPA_PARAM_Props) return;

    AudioNode *node = data;
    float vol = node->volume;
    int muted = node->muted;
    uint32_t n_ch = node->n_channels;

    if (parse_props(param, &vol, &muted, &n_ch)) {
        node->volume     = vol;
        node->muted      = muted;
        node->n_channels = n_ch;
        schedule_node_update(node);
    }
}

static const struct pw_node_events node_events = {
    PW_VERSION_NODE_EVENTS,
    .param = on_node_param,
};

// ---------------------------------------------------------------------------
// PipeWire metadata events
// ---------------------------------------------------------------------------

static int on_metadata_property(void *data,
                                uint32_t subject,
                                const char *key,
                                const char *type,
                                const char *value) {
    (void)type;
    if (subject != PW_ID_CORE) return 0;
    if (!key) return 0;

    ShellAudioCtx *ctx = data;
    int changed = 0;

    if (strcmp(key, "default.audio.sink") == 0) {
        free(ctx->default_sink);
        ctx->default_sink = parse_default_name(value);
        changed = 1;
    } else if (strcmp(key, "default.audio.source") == 0) {
        free(ctx->default_source);
        ctx->default_source = parse_default_name(value);
        changed = 1;
    }

    if (changed) schedule_default_changed(ctx);
    return 0;
}

static const struct pw_metadata_events meta_events = {
    PW_VERSION_METADATA_EVENTS,
    .property = on_metadata_property,
};

// ---------------------------------------------------------------------------
// PipeWire registry events
// ---------------------------------------------------------------------------

static void on_registry_global(void *data, uint32_t id,
                                uint32_t permissions, const char *type,
                                uint32_t version, const struct spa_dict *props) {
    (void)permissions; (void)version;
    ShellAudioCtx *ctx = data;

    if (strcmp(type, PW_TYPE_INTERFACE_Node) == 0) {
        const char *media_class = props ? spa_dict_lookup(props, PW_KEY_MEDIA_CLASS) : NULL;
        if (!media_class) return;

        int is_sink   = (strcmp(media_class, "Audio/Sink") == 0);
        int is_source = (strcmp(media_class, "Audio/Source") == 0);
        int is_stream = (strncmp(media_class, "Stream/", 7) == 0 &&
                         strstr(media_class, "Audio") != NULL);

        if (!is_sink && !is_source && !is_stream) return;

        const char *name = spa_dict_lookup(props, PW_KEY_NODE_NAME);
        const char *nick = spa_dict_lookup(props, PW_KEY_NODE_NICK);
        if (!nick) nick = spa_dict_lookup(props, PW_KEY_NODE_DESCRIPTION);
        if (!nick) nick = name;

        AudioNode *node = calloc(1, sizeof(*node));
        if (!node) return;

        node->id        = id;
        node->name      = strdup(name ? name : "");
        node->nick      = strdup(nick ? nick : "");
        node->is_sink   = is_sink;
        node->is_stream = is_stream;
        node->volume    = -1.0f;
        node->muted     = -1;
        node->n_channels = 0;
        node->ctx       = ctx;

        node->proxy = pw_registry_bind(ctx->registry, id,
                                       PW_TYPE_INTERFACE_Node, PW_VERSION_NODE, 0);
        if (!node->proxy) {
            free(node->name);
            free(node->nick);
            free(node);
            return;
        }

        pw_node_add_listener(node->proxy, &node->proxy_listener, &node_events, node);

        uint32_t param_ids[] = { SPA_PARAM_Props };
        pw_node_subscribe_params(node->proxy, param_ids, 1);

        node->next = ctx->nodes;
        ctx->nodes = node;

        schedule_node_update(node);

    } else if (strcmp(type, PW_TYPE_INTERFACE_Metadata) == 0) {
        const char *mname = props ? spa_dict_lookup(props, PW_KEY_METADATA_NAME) : NULL;
        if (!mname || strcmp(mname, "default") != 0) return;
        if (ctx->metadata) return;

        ctx->metadata = pw_registry_bind(ctx->registry, id,
                                         PW_TYPE_INTERFACE_Metadata, PW_VERSION_METADATA, 0);
        if (!ctx->metadata) return;

        pw_metadata_add_listener(ctx->metadata, &ctx->metadata_listener, &meta_events, ctx);
    }
}

static void on_registry_global_remove(void *data, uint32_t id) {
    ShellAudioCtx *ctx = data;

    AudioNode **pp = &ctx->nodes;
    while (*pp) {
        AudioNode *node = *pp;
        if (node->id == id) {
            *pp = node->next;

            NodeRemovedEvent *ev = calloc(1, sizeof(*ev));
            if (ev) {
                ev->ctx = ctx;
                ev->id  = id;
                shell_schedule_idle((shell_idle_fn)idle_node_removed, ev);
            }

            spa_hook_remove(&node->proxy_listener);
            pw_proxy_destroy((struct pw_proxy *)node->proxy);
            free(node->name);
            free(node->nick);
            free(node);
            return;
        }
        pp = &node->next;
    }
}

static const struct pw_registry_events registry_events = {
    PW_VERSION_REGISTRY_EVENTS,
    .global        = on_registry_global,
    .global_remove = on_registry_global_remove,
};

// ---------------------------------------------------------------------------
// Lifecycle
// ---------------------------------------------------------------------------

ShellAudioCtx *shell_audio_init(
    ShellAudioNodeFn        on_node_update,
    ShellAudioNodeRemovedFn on_node_removed,
    ShellAudioDefaultFn     on_default_changed,
    void                   *user)
{
    pw_init(NULL, NULL);

    ShellAudioCtx *ctx = calloc(1, sizeof(*ctx));
    if (!ctx) return NULL;

    ctx->on_node_update     = on_node_update;
    ctx->on_node_removed    = on_node_removed;
    ctx->on_default_changed = on_default_changed;
    ctx->user               = user;

    ctx->loop = pw_thread_loop_new("zig-shell-audio", NULL);
    if (!ctx->loop) goto err_free;

    ctx->context = pw_context_new(pw_thread_loop_get_loop(ctx->loop), NULL, 0);
    if (!ctx->context) goto err_loop;

    return ctx;

err_loop:
    pw_thread_loop_destroy(ctx->loop);
err_free:
    free(ctx);
    return NULL;
}

int shell_audio_start(ShellAudioCtx *ctx) {
    if (pw_thread_loop_start(ctx->loop) != 0) return -1;

    pw_thread_loop_lock(ctx->loop);

    ctx->core = pw_context_connect(ctx->context, NULL, 0);
    if (!ctx->core) goto err_unlock;

    ctx->registry = pw_core_get_registry(ctx->core, PW_VERSION_REGISTRY, 0);
    if (!ctx->registry) goto err_core;

    pw_registry_add_listener(ctx->registry, &ctx->registry_listener,
                             &registry_events, ctx);

    pw_thread_loop_unlock(ctx->loop);
    return 0;

err_core:
    pw_core_disconnect(ctx->core);
    ctx->core = NULL;
err_unlock:
    pw_thread_loop_unlock(ctx->loop);
    pw_thread_loop_stop(ctx->loop);
    return -1;
}

void shell_audio_stop(ShellAudioCtx *ctx) {
    pw_thread_loop_lock(ctx->loop);

    // Destroy node proxies
    AudioNode *node = ctx->nodes;
    while (node) {
        AudioNode *next = node->next;
        spa_hook_remove(&node->proxy_listener);
        pw_proxy_destroy((struct pw_proxy *)node->proxy);
        free(node->name);
        free(node->nick);
        free(node);
        node = next;
    }
    ctx->nodes = NULL;

    if (ctx->metadata) {
        spa_hook_remove(&ctx->metadata_listener);
        pw_proxy_destroy((struct pw_proxy *)ctx->metadata);
        ctx->metadata = NULL;
    }

    if (ctx->registry) {
        spa_hook_remove(&ctx->registry_listener);
        pw_proxy_destroy((struct pw_proxy *)ctx->registry);
        ctx->registry = NULL;
    }

    if (ctx->core) {
        pw_core_disconnect(ctx->core);
        ctx->core = NULL;
    }

    pw_thread_loop_unlock(ctx->loop);
    pw_thread_loop_stop(ctx->loop);
}

void shell_audio_free(ShellAudioCtx *ctx) {
    if (!ctx) return;
    if (ctx->context) pw_context_destroy(ctx->context);
    if (ctx->loop)    pw_thread_loop_destroy(ctx->loop);
    free(ctx->default_sink);
    free(ctx->default_source);
    free(ctx);
    pw_deinit();
}

// ---------------------------------------------------------------------------
// Commands
// ---------------------------------------------------------------------------

static AudioNode *find_node(ShellAudioCtx *ctx, uint32_t id) {
    for (AudioNode *n = ctx->nodes; n; n = n->next)
        if (n->id == id) return n;
    return NULL;
}

int shell_audio_set_volume(ShellAudioCtx *ctx, uint32_t id, float linear_volume) {
    pw_thread_loop_lock(ctx->loop);
    AudioNode *node = find_node(ctx, id);
    int r = -1;
    if (node) {
        uint8_t buf[1024];
        struct spa_pod *param = build_volume_pod(buf, sizeof(buf), linear_volume, node->n_channels);
        if (param) r = pw_node_set_param(node->proxy, SPA_PARAM_Props, 0, param);
    }
    pw_thread_loop_unlock(ctx->loop);
    return r;
}

int shell_audio_set_mute(ShellAudioCtx *ctx, uint32_t id, int muted) {
    pw_thread_loop_lock(ctx->loop);
    AudioNode *node = find_node(ctx, id);
    int r = -1;
    if (node) {
        uint8_t buf[256];
        struct spa_pod *param = build_mute_pod(buf, sizeof(buf), muted);
        if (param) r = pw_node_set_param(node->proxy, SPA_PARAM_Props, 0, param);
    }
    pw_thread_loop_unlock(ctx->loop);
    return r;
}

int shell_audio_set_default(ShellAudioCtx *ctx, const char *name, int is_source) {
    if (!ctx->metadata || !name) return -1;

    char value[512];
    snprintf(value, sizeof(value), "{\"name\":\"%s\"}", name);
    const char *key = is_source ? "default.audio.source" : "default.audio.sink";

    pw_thread_loop_lock(ctx->loop);
    int r = pw_metadata_set_property(ctx->metadata, PW_ID_CORE, key,
                                     "Spa:String:JSON", value);
    pw_thread_loop_unlock(ctx->loop);
    return r;
}
