#include "BIModAPI.h"

#include <stdio.h>
#include <string.h>

#define HELLO_MOD_PATH_CAPACITY 1024u

static const BIModHostAPI *g_host_api;
static char g_data_directory[HELLO_MOD_PATH_CAPACITY];

static void hello_log(int level, const char *message) {
    if (g_host_api != NULL && g_host_api->log != NULL) {
        g_host_api->log(g_host_api->user_data, level, message);
    }
}

static void hello_record_event(const char *event) {
    if (event == NULL || g_data_directory[0] == '\0') return;

    char file_path[HELLO_MOD_PATH_CAPACITY + 32u];
    int written = snprintf(file_path, sizeof(file_path), "%s/diagnostics.log",
                           g_data_directory);
    if (written <= 0 || (size_t)written >= sizeof(file_path)) {
        hello_log(0, "[HelloMod] diagnostics path is too long");
        return;
    }

    FILE *file = fopen(file_path, "a");
    if (file == NULL) {
        hello_log(0, "[HelloMod] could not open diagnostics.log");
        return;
    }

    (void)fprintf(file, "%s\n", event);
    (void)fflush(file);
    (void)fclose(file);
}

static BIModResult hello_load(BIModInstance *instance,
                              const BIModHostAPI *host,
                              void **mod_state) {
    if (mod_state != NULL) *mod_state = NULL;
    if (host == NULL || host->struct_size < sizeof(BIModHostAPI) ||
        host->abi_major != BI_MOD_ABI_MAJOR || host->log == NULL) {
        return BI_MOD_ERROR_UNSUPPORTED_ABI;
    }

    g_host_api = host;
    hello_log(1, "[HelloMod] load callback reached");
    hello_log(1, "[HelloMod] host ABI accepted");

    if (host->get_game_version != NULL) {
        const char *version = host->get_game_version(host->user_data);
        hello_log(1, version != NULL
            ? "[HelloMod] game version is available"
            : "[HelloMod] game version API returned unavailable");
    }

    if (host->get_mod_data_directory != NULL) {
        const char *directory =
            host->get_mod_data_directory(instance, host->user_data);
        if (directory != NULL) {
            size_t length = strlen(directory);
            if (length < sizeof(g_data_directory)) {
                memcpy(g_data_directory, directory, length + 1u);
                hello_log(1, "[HelloMod] mod data directory acquired");
                hello_record_event("load callback reached");
            } else {
                hello_log(0, "[HelloMod] mod data directory path too long");
            }
        } else {
            hello_log(0, "[HelloMod] mod data directory unavailable");
        }
    } else {
        hello_log(0, "[HelloMod] host has no mod data directory API");
    }

    return BI_MOD_OK;
}

static BIModResult hello_enable(BIModInstance *instance, void *mod_state) {
    (void)instance;
    (void)mod_state;
    hello_log(1, "[HelloMod] enable callback reached");
    hello_record_event("enable callback reached");
    return BI_MOD_OK;
}

static void hello_disable(BIModInstance *instance, void *mod_state) {
    (void)instance;
    (void)mod_state;
    hello_log(1, "[HelloMod] disable callback reached");
    hello_record_event("disable callback reached");
}

static void hello_unload(BIModInstance *instance, void *mod_state) {
    (void)instance;
    (void)mod_state;
    hello_log(1, "[HelloMod] unload callback reached");
    hello_record_event("unload callback reached");
    g_data_directory[0] = '\0';
    g_host_api = NULL;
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
