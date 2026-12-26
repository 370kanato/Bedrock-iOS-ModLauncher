#include "BIModAPI.h"

#include <stdlib.h>

typedef struct BIHelloModState {
    unsigned int lifecycle_marker;
} BIHelloModState;

static BIModResult hello_load(BIModInstance *instance,
                              const BIModHostAPI *host,
                              void **mod_state) {
    (void)instance;
    if (host == NULL || mod_state == NULL || host->log == NULL) {
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    BIHelloModState *state = (BIHelloModState *)calloc(1, sizeof(*state));
    if (state == NULL) return BI_MOD_ERROR_INITIALIZATION;
    state->lifecycle_marker = 1u;
    *mod_state = state;
    host->log(host->user_data, 2, "HelloMod: load callback succeeded");
    return BI_MOD_OK;
}

static BIModResult hello_enable(BIModInstance *instance, void *mod_state) {
    (void)instance;
    BIHelloModState *state = (BIHelloModState *)mod_state;
    if (state == NULL || state->lifecycle_marker != 1u) {
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    state->lifecycle_marker = 2u;
    return BI_MOD_OK;
}

static void hello_disable(BIModInstance *instance, void *mod_state) {
    (void)instance;
    BIHelloModState *state = (BIHelloModState *)mod_state;
    if (state != NULL) state->lifecycle_marker = 3u;
}

static void hello_unload(BIModInstance *instance, void *mod_state) {
    (void)instance;
    BIHelloModState *state = (BIHelloModState *)mod_state;
    if (state != NULL) {
        state->lifecycle_marker = 4u;
        free(state);
    }
}

static const BIModRegistration g_hello_registration = {
    .struct_size = sizeof(BIModRegistration),
    .descriptor = {
        .struct_size = sizeof(BIModDescriptor),
        .abi_major = BI_MOD_ABI_MAJOR,
        .abi_minor = BI_MOD_ABI_MINOR,
        .mod_id = "org.bedrockios.test.hello",
        .version = "1.0.0",
        .display_name = "Hello Native MOD"
    },
    .callbacks = {
        .struct_size = sizeof(BIModCallbacks),
        .load = hello_load,
        .enable = hello_enable,
        .disable = hello_disable,
        .unload = hello_unload
    }
};

__attribute__((visibility("default")))
const BIModRegistration *BIModGetRegistration(void) {
    return &g_hello_registration;
}
