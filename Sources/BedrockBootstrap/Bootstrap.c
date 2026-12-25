#include "BIBootstrap.h"

#if defined(__APPLE__)

#include <limits.h>
#include <os/log.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define BI_BOOTSTRAP_MAX_MODS 32u
#define BI_BOOTSTRAP_STRING_LIMIT 256u

struct BIModHostContext {
    uint32_t reserved;
};

struct BIModInstance {
    uint32_t slot;
    const char *mod_id;
};

typedef struct BIModLoadedRecord {
    CFBundleRef bundle;
    const BIModRegistration *registration;
    BIModInstance instance;
    void *mod_state;
    bool active;
} BIModLoadedRecord;

static struct BIModHostContext g_host_context = {0};
static BIModLoadedRecord g_records[BI_BOOTSTRAP_MAX_MODS];
static uint32_t g_record_count = 0;

static void bi_host_log(void *user_data, int level, const char *message) {
    (void)user_data;
    if (message == NULL) return;

    os_log_type_t type = OS_LOG_TYPE_DEFAULT;
    if (level <= 0) type = OS_LOG_TYPE_ERROR;
    else if (level == 1) type = OS_LOG_TYPE_INFO;
    else if (level >= 3) type = OS_LOG_TYPE_DEBUG;

    os_log_with_type(OS_LOG_DEFAULT, type, "%{public}s", message);
}

static const char *bi_host_game_version(void *user_data) {
    (void)user_data;
    /* No stable public Minecraft iOS version API has been established yet. */
    return NULL;
}

static const char *bi_host_mod_data_directory(void *user_data) {
    (void)user_data;
    static char path[PATH_MAX];
    const char *home = getenv("HOME");
    if (home == NULL || home[0] == '\0') return NULL;
    int written = snprintf(path, sizeof(path), "%s/Documents/BedrockIOSMods", home);
    if (written <= 0 || (size_t)written >= sizeof(path)) return NULL;
    return path;
}

static const BIModHostAPI g_host_api = {
    .struct_size = sizeof(BIModHostAPI),
    .abi_major = BI_MOD_ABI_MAJOR,
    .abi_minor = BI_MOD_ABI_MINOR,
    .user_data = &g_host_context,
    .log = bi_host_log,
    .get_game_version = bi_host_game_version,
    .get_mod_data_directory = bi_host_mod_data_directory
};

static bool bi_copy_url_path(CFURLRef url, char *buffer, size_t capacity) {
    if (url == NULL || buffer == NULL || capacity == 0) return false;
    CFStringRef path = CFURLCopyFileSystemPath(url, kCFURLPOSIXPathStyle);
    if (path == NULL) return false;
    bool ok = CFStringGetCString(path, buffer, (CFIndex)capacity, kCFStringEncodingUTF8);
    CFRelease(path);
    return ok;
}

static bool bi_is_direct_framework_child(const char *frameworks_path,
                                         const char *candidate_path) {
    if (frameworks_path == NULL || candidate_path == NULL) return false;
    size_t root_length = strlen(frameworks_path);
    while (root_length > 1 && frameworks_path[root_length - 1] == '/') {
        root_length--;
    }
    if (strncmp(frameworks_path, candidate_path, root_length) != 0 ||
        candidate_path[root_length] != '/') {
        return false;
    }

    const char *component = candidate_path + root_length + 1;
    if (component[0] == '\0' || strchr(component, '/') != NULL) return false;
    size_t component_length = strlen(component);
    const char suffix[] = ".framework";
    return component_length > sizeof(suffix) - 1 &&
           strcmp(component + component_length - (sizeof(suffix) - 1), suffix) == 0;
}

static bool bi_valid_string(const char *value) {
    return value != NULL && value[0] != '\0' &&
           strnlen(value, BI_BOOTSTRAP_STRING_LIMIT) < BI_BOOTSTRAP_STRING_LIMIT;
}

static bool bi_has_duplicate_id(const char *mod_id) {
    for (uint32_t index = 0; index < g_record_count; index++) {
        const BIModRegistration *registration = g_records[index].registration;
        if (registration != NULL && registration->descriptor.mod_id != NULL &&
            strcmp(registration->descriptor.mod_id, mod_id) == 0) {
            return true;
        }
    }
    return false;
}

BIModResult BIModBootstrapLoadFramework(BIModFrameworkURL frameworkURL) {
    if (frameworkURL == NULL) return BI_MOD_ERROR_INVALID_ARGUMENT;
    if (g_record_count >= BI_BOOTSTRAP_MAX_MODS) return BI_MOD_ERROR_INITIALIZATION;

    CFBundleRef main_bundle = CFBundleGetMainBundle();
    if (main_bundle == NULL) return BI_MOD_ERROR_INITIALIZATION;

    CFURLRef frameworks_url = CFBundleCopyPrivateFrameworksURL(main_bundle);
    if (frameworks_url == NULL) return BI_MOD_ERROR_INITIALIZATION;

    char frameworks_path[PATH_MAX];
    char candidate_path[PATH_MAX];
    bool paths_ok = bi_copy_url_path(frameworks_url, frameworks_path, sizeof(frameworks_path)) &&
                    bi_copy_url_path(frameworkURL, candidate_path, sizeof(candidate_path));
    CFRelease(frameworks_url);
    if (!paths_ok || !bi_is_direct_framework_child(frameworks_path, candidate_path)) {
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    struct stat item_stat;
    if (lstat(candidate_path, &item_stat) != 0 ||
        !S_ISDIR(item_stat.st_mode) || S_ISLNK(item_stat.st_mode)) {
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    CFBundleRef bundle = CFBundleCreate(kCFAllocatorDefault, frameworkURL);
    if (bundle == NULL) return BI_MOD_ERROR_INITIALIZATION;
    if (!CFBundleLoadExecutable(bundle)) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INITIALIZATION;
    }

    void *symbol = CFBundleGetFunctionPointerForName(bundle, CFSTR("BIModGetRegistration"));
    if (symbol == NULL) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    typedef const BIModRegistration *(*BIModGetRegistrationFunction)(void);
    BIModGetRegistrationFunction get_registration = (BIModGetRegistrationFunction)symbol;
    const BIModRegistration *registration = get_registration();
    if (registration == NULL || registration->struct_size < sizeof(BIModRegistration)) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    const BIModDescriptor *descriptor = &registration->descriptor;
    const BIModCallbacks *callbacks = &registration->callbacks;
    if (descriptor->struct_size < sizeof(BIModDescriptor) ||
        callbacks->struct_size < sizeof(BIModCallbacks) ||
        !bi_valid_string(descriptor->mod_id) ||
        !bi_valid_string(descriptor->version) ||
        !bi_valid_string(descriptor->display_name) ||
        callbacks->load == NULL || callbacks->enable == NULL ||
        callbacks->disable == NULL || callbacks->unload == NULL) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    if (descriptor->abi_major != BI_MOD_ABI_MAJOR ||
        descriptor->abi_minor > BI_MOD_ABI_MINOR) {
        CFRelease(bundle);
        return BI_MOD_ERROR_UNSUPPORTED_ABI;
    }
    if (bi_has_duplicate_id(descriptor->mod_id)) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    BIModInstance instance = {
        .slot = g_record_count,
        .mod_id = descriptor->mod_id
    };
    void *mod_state = NULL;
    BIModResult result = callbacks->load(&instance, &g_host_api, &mod_state);
    if (result != BI_MOD_OK) {
        if (mod_state != NULL) callbacks->unload(&instance, mod_state);
        CFRelease(bundle);
        return result;
    }

    result = callbacks->enable(&instance, mod_state);
    if (result != BI_MOD_OK) {
        callbacks->unload(&instance, mod_state);
        CFRelease(bundle);
        return result;
    }

    g_records[g_record_count].bundle = bundle;
    g_records[g_record_count].registration = registration;
    g_records[g_record_count].instance = instance;
    g_records[g_record_count].mod_state = mod_state;
    g_records[g_record_count].active = true;
    g_record_count++;

    bi_host_log(&g_host_context, 2, "Native MOD Framework loaded and enabled");
    return BI_MOD_OK;
}

void BIModBootstrapDisableAll(void) {
    for (uint32_t index = g_record_count; index > 0; index--) {
        BIModLoadedRecord *record = &g_records[index - 1];
        if (!record->active || record->registration == NULL) continue;
        const BIModCallbacks *callbacks = &record->registration->callbacks;
        callbacks->disable(&record->instance, record->mod_state);
        callbacks->unload(&record->instance, record->mod_state);
        record->mod_state = NULL;
        record->active = false;
    }
}

uint32_t BIModBootstrapLoadedCount(void) {
    uint32_t active_count = 0;
    for (uint32_t index = 0; index < g_record_count; index++) {
        if (g_records[index].active) active_count++;
    }
    return active_count;
}

__attribute__((constructor))
static void bi_bootstrap_constructor(void) {
    os_log(OS_LOG_DEFAULT, "Bedrock native MOD Bootstrap constructor reached");
}

#else

BIModResult BIModBootstrapLoadFramework(BIModFrameworkURL frameworkURL) {
    (void)frameworkURL;
    return BI_MOD_ERROR_INITIALIZATION;
}

void BIModBootstrapDisableAll(void) {}
uint32_t BIModBootstrapLoadedCount(void) { return 0; }

#endif
