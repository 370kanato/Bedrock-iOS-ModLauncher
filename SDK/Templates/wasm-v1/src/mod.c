#include <stdint.h>

/* ABI v1 starter: no imports, no ambient capabilities. */
__attribute__((export_name("bemod_on_start")))
int32_t bemod_on_start(void) {
    return 0;
}

__attribute__((export_name("bemod_on_stop")))
int32_t bemod_on_stop(void) {
    return 0;
}
