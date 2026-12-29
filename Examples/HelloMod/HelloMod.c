#include "BIModAPI.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define HELLO_MOD_PATH_CAPACITY 1024u

typedef struct HelloModState {
    const BIModHostAPI *host;
    char data_directory[HELLO_MOD_PATH_CAPACITY];
} HelloModState;

static void hello_log(const HelloModState *state, int level, const char *message) {
    if (state != NULL && state->host != NULL && state->host->log != NULL) {
        state->host->log(state->host->user_data, level, message);
    }
}

static void hello_record_event(const HelloModState *state, const char *event) {
    if (state == NULL || event == NULL || state->data_directory[0] == '\0') return;

    char file_path[HELLO_MOD_PATH_CAPACITY + 32u];
    int written = snprintf(file_path, sizeof(file_path), "%s/diagnostics.log",
                           state->data_directory);
    if (written <= 0 || (size_t)written >= sizeof(file_path)) {
        hello_log(state, 0, "[HelloMod] diagnostics path is too long");
        return;
    }

    FILE *file = fopen(file_path, "a");
    if (file == NULL) {
        hello_log(state, 0, "[HelloMod] could not open diagnostics.log");
        return;
    }

    (void)fprintf(file, "%s\n", event);
    (void)fflush(file);
    (void)fclose(file);
}

static BIModResult hello_load(BIModInstance *instance,
                              const BIModHostAPI *host,
                              void **mod_state) {
    if (mod_state == NULL) return BI_MOD_ERROR_INVALID_ARGUMENT;
    *mod_state = NULL;
    if (instance == NULL || host == NULL ||
        host->struct_size < offsetof(BIModHostAPI, log) + sizeof(host->log) ||
        host->abi_major != BI_MOD_ABI_MAJOR || host->log == NULL) {
        return BI_MOD_ERROR_UNSUPPORTED_ABI;
    }

    HelloModState *state = (HelloModState *)calloc(1, sizeof(*state));
    if (state == NULL) return BI_MOD_ERROR_INITIALIZATION;
    state->host = host;

    hello_log(state, 1, "[HelloMod] load callback reached");
    hello_log(state, 1, "[HelloMod] host ABI accepted");

    if (host->struct_size >= offsetof(BIModHostAPI, get_host_app_version) +
                             sizeof(host->get_host_app_version) &&
        host->get_host_app_version != NULL) {
        const char *version = host->get_host_app_version(host->user_data);
        hello_log(state, 1, version != NULL
            ? "[HelloMod] host app version metadata is available"
            : "[HelloMod] host app version metadata is unavailable");
    }
    hello_log(state, 1, "[HelloMod] Minecraft game version API is not available");

    if (host->struct_size >= offsetof(BIModHostAPI, get_mod_data_directory) +
                             sizeof(host->get_mod_data_directory) &&
        host->get_mod_data_directory != NULL) {
        const char *directory =
            host->get_mod_data_directory(instance, host->user_data);
        if (directory != NULL) {
            size_t length = strnlen(directory, sizeof(state->data_directory));
            if (length < sizeof(state->data_directory)) {
                memcpy(state->data_directory, directory, length + 1u);
                hello_log(state, 1, "[HelloMod] mod data directory acquired");
                hello_record_event(state, "load callback reached");
            } else {
                hello_log(state, 0, "[HelloMod] mod data directory path too long");
            }
        } else {
            hello_log(state, 0, "[HelloMod] mod data directory unavailable");
        }
    } else {
        hello_log(state, 0, "[HelloMod] host has no mod data directory API");
    }

    *mod_state = state;
    return BI_MOD_OK;
}

static BIModResult hello_enable(BIModInstance *instance, void *mod_state) {
    (void)instance;
    HelloModState *state = (HelloModState *)mod_state;
    if (state == NULL) return BI_MOD_ERROR_INVALID_ARGUMENT;
    hello_log(state, 1, "[HelloMod] enable callback reached");
    hello_record_event(state, "enable callback reached");
    return BI_MOD_OK;
}

static void hello_disable(BIModInstance *instance, void *mod_state) {
    (void)instance;
    HelloModState *state = (HelloModState *)mod_state;
    if (state == NULL) return;
    hello_log(state, 1, "[HelloMod] disable callback reached");
    hello_record_event(state, "disable callback reached");
}

static void hello_unload(BIModInstance *instance, void *mod_state) {
    (void)instance;
    HelloModState *state = (HelloModState *)mod_state;
    if (state == NULL) return;
    hello_log(state, 1, "[HelloMod] unload callback reached");
    hello_record_event(state, "unload callback reached");
    free(state);
}

static const BIModRegistration g_registration = {
    .struct_size = sizeof(BIModRegistration),
    .descriptor = {
        .struct_size = sizeof(BIModDescriptor),
        .abi_major = BI_MOD_ABI_MAJOR,
        .abi_minor = BI_MOD_ABI_MINOR,
        .mod_id = "org.bedrockios.hellomod",
        .version = "0.2.0",
        .display_name = "Hello MOD (diagnostic)"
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
    return &g_registration;
}
