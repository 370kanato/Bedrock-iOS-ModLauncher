#include <stdint.h>

/* Current ABI v3 host imports. Snapshot data is copied JSON, never an engine pointer. */
__attribute__((import_module("bemod"), import_name("log")))
extern int32_t bemod_log(const char *message, int32_t length);

__attribute__((import_module("bemod"), import_name("game_snapshot")))
extern int32_t bemod_game_snapshot(uint8_t *output, int32_t capacity);

static uint8_t snapshot_buffer[64 * 1024];

static void log_text(const char *message, int32_t length) {
    (void)bemod_log(message, length);
}

static void observe_snapshot(void) {
    int32_t length = bemod_game_snapshot(snapshot_buffer, (int32_t)sizeof(snapshot_buffer));
    if (length > 0 && length <= (int32_t)sizeof(snapshot_buffer)) {
        (void)bemod_log((const char *)snapshot_buffer, length);
    }
}

__attribute__((export_name("bemod_on_start")))
void bemod_on_start(void) {
    static const char message[] = "F3 observer started; waiting for verified game events";
    log_text(message, (int32_t)(sizeof(message) - 1));
}

__attribute__((export_name("bemod_on_tick")))
void bemod_on_tick(void) {
    observe_snapshot();
}

__attribute__((export_name("bemod_on_render")))
void bemod_on_render(void) {
    /* Render-frame observer only. This callback cannot draw into Minecraft. */
    observe_snapshot();
}

__attribute__((export_name("bemod_on_stop")))
void bemod_on_stop(void) {
    static const char message[] = "F3 observer stopped";
    log_text(message, (int32_t)(sizeof(message) - 1));
}
