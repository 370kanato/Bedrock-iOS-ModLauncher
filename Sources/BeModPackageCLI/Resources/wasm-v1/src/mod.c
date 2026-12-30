#include <stdint.h>

/* Built-in diagnostic import. No filesystem, network, or game APIs are exposed. */
__attribute__((import_module("bemod"), import_name("log")))
extern int32_t bemod_log(const char *message, int32_t length);

static void log_message(const char *message, int32_t length) {
    (void)bemod_log(message, length);
}

__attribute__((export_name("bemod_on_start")))
void bemod_on_start(void) {
    static const char message[] = "Hello from BeMod WASM";
    log_message(message, (int32_t)(sizeof(message) - 1));
}

__attribute__((export_name("bemod_on_stop")))
void bemod_on_stop(void) {
    static const char message[] = "BeMod WASM stopped";
    log_message(message, (int32_t)(sizeof(message) - 1));
}
