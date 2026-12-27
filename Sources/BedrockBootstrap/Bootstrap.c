#include "BIBootstrap.h"

#if defined(__APPLE__)

#include <dirent.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <limits.h>
#include <os/log.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define BI_BOOTSTRAP_MAX_MODS 32u
#define BI_BOOTSTRAP_STRING_LIMIT 256u
#define BI_BOOTSTRAP_MAX_LOAD_ORDER_BYTES 8192

struct BIModHostContext {
    uint32_t reserved;
};

struct BIModInstance {
    uint32_t slot;
    const char *mod_id;
};

typedef struct BIModLoadedRecord {
    CFBundleRef bundle;
    CFURLRef framework_url;
    const BIModRegistration *registration;
    BIModInstance instance;
    void *mod_state;
    bool active;
} BIModLoadedRecord;

static struct BIModHostContext g_host_context = {0};
static BIModLoadedRecord g_records[BI_BOOTSTRAP_MAX_MODS];
static uint32_t g_record_count = 0;
static bool g_registry_mutating = false;
static char g_last_error[256] = "No load attempt yet";

static void bi_set_last_error(const char *message) {
    if (message == NULL) message = "Unknown loader error";
    (void)snprintf(g_last_error, sizeof(g_last_error), "%s", message);
}

static bool bi_valid_mod_id(const char *value);

static bool bi_bundle_identifier_matches(CFBundleRef bundle, const char *mod_id) {
    if (bundle == NULL || mod_id == NULL) return false;
    CFStringRef identifier = CFBundleGetIdentifier(bundle);
    CFStringRef expected = CFStringCreateWithCString(
        kCFAllocatorDefault, mod_id, kCFStringEncodingUTF8
    );
    if (identifier == NULL || expected == NULL) {
        if (expected != NULL) CFRelease(expected);
        return false;
    }
    bool matches = CFStringCompare(identifier, expected, 0) == kCFCompareEqualTo;
    CFRelease(expected);
    return matches;
}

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

static char g_mod_data_root_path[PATH_MAX];
static bool g_mod_data_root_ready = false;
static pthread_once_t g_mod_data_root_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t g_mod_data_path_lock = PTHREAD_MUTEX_INITIALIZER;
static char g_mod_data_paths[BI_BOOTSTRAP_MAX_MODS][PATH_MAX];
static char g_mod_data_ids[BI_BOOTSTRAP_MAX_MODS][BI_BOOTSTRAP_STRING_LIMIT];
static bool g_mod_data_path_ready[BI_BOOTSTRAP_MAX_MODS];

static void bi_initialize_mod_data_root(void) {
    const char *home = getenv("HOME");
    if (home == NULL || home[0] == '\0') return;
    int written = snprintf(
        g_mod_data_root_path, sizeof(g_mod_data_root_path),
        "%s/Documents/BedrockIOSMods", home
    );
    if (written <= 0 || (size_t)written >= sizeof(g_mod_data_root_path)) return;
    if (mkdir(g_mod_data_root_path, 0700) != 0 && errno != EEXIST) return;
    struct stat directory_stat;
    if (lstat(g_mod_data_root_path, &directory_stat) != 0 ||
        !S_ISDIR(directory_stat.st_mode) || S_ISLNK(directory_stat.st_mode) ||
        (directory_stat.st_mode & 077) != 0) {
        return;
    }
    g_mod_data_root_ready = true;
}

static const char *bi_host_mod_data_directory(const BIModInstance *instance,
                                               void *user_data) {
    (void)user_data;
    if (instance == NULL || instance->slot >= BI_BOOTSTRAP_MAX_MODS ||
        !bi_valid_mod_id(instance->mod_id)) {
        return NULL;
    }
    if (pthread_once(&g_mod_data_root_once, bi_initialize_mod_data_root) != 0 ||
        !g_mod_data_root_ready) {
        return NULL;
    }
    if (pthread_mutex_lock(&g_mod_data_path_lock) != 0) return NULL;

    const size_t selected = instance->slot;
    if (!g_mod_data_path_ready[selected] ||
        strcmp(g_mod_data_ids[selected], instance->mod_id) != 0) {
        int written = snprintf(
            g_mod_data_paths[selected], sizeof(g_mod_data_paths[selected]),
            "%s/%s", g_mod_data_root_path, instance->mod_id
        );
        if (written > 0 && (size_t)written < sizeof(g_mod_data_paths[selected]) &&
            (mkdir(g_mod_data_paths[selected], 0700) == 0 || errno == EEXIST)) {
            struct stat directory_stat;
            if (lstat(g_mod_data_paths[selected], &directory_stat) == 0 &&
                S_ISDIR(directory_stat.st_mode) && !S_ISLNK(directory_stat.st_mode) &&
                (directory_stat.st_mode & 077) == 0) {
                size_t id_length = strlen(instance->mod_id);
                memcpy(g_mod_data_ids[selected], instance->mod_id, id_length + 1);
                g_mod_data_path_ready[selected] = true;
            } else {
                g_mod_data_path_ready[selected] = false;
                g_mod_data_ids[selected][0] = '\0';
            }
        }
    }

    const char *result = NULL;
    if (g_mod_data_path_ready[selected] &&
        strcmp(g_mod_data_ids[selected], instance->mod_id) == 0) {
        result = g_mod_data_paths[selected];
    }
    pthread_mutex_unlock(&g_mod_data_path_lock);
    return result;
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

/* iOS app-level embedded frameworks are located at <App>.app/Frameworks. */
static CFURLRef bi_copy_app_frameworks_url(CFBundleRef main_bundle) {
    if (main_bundle == NULL) return NULL;
    CFURLRef app_url = CFBundleCopyBundleURL(main_bundle);
    if (app_url == NULL) return NULL;
    CFURLRef frameworks_url = CFURLCreateCopyAppendingPathComponent(
        kCFAllocatorDefault, app_url, CFSTR("Frameworks"), true);
    CFRelease(app_url);
    if (frameworks_url == NULL) return NULL;

    char app_frameworks_path[PATH_MAX];
    if (!bi_copy_url_path(frameworks_url, app_frameworks_path,
                          sizeof(app_frameworks_path))) {
        CFRelease(frameworks_url);
        return NULL;
    }
    struct stat directory_stat;
    if (lstat(app_frameworks_path, &directory_stat) != 0 ||
        !S_ISDIR(directory_stat.st_mode) || S_ISLNK(directory_stat.st_mode)) {
        CFRelease(frameworks_url);
        return NULL;
    }
    return frameworks_url;
}

static bool bi_is_direct_framework_child(const char *frameworks_path,
                                         const char *candidate_path) {
    if (frameworks_path == NULL || candidate_path == NULL) return false;
    size_t root_length = strlen(frameworks_path);
    while (root_length > 1 && frameworks_path[root_length - 1] == '/') {
        root_length--;
    }
    size_t candidate_length = strlen(candidate_path);
    while (candidate_length > root_length + 1 &&
           candidate_path[candidate_length - 1] == '/') {
        candidate_length--;
    }
    if (candidate_length <= root_length + 1 ||
        strncmp(frameworks_path, candidate_path, root_length) != 0 ||
        candidate_path[root_length] != '/') {
        return false;
    }

    const char *component = candidate_path + root_length + 1;
    size_t component_length = candidate_length - root_length - 1;
    if (component_length == 0 || memchr(component, '/', component_length) != NULL) return false;
    const char suffix[] = ".framework";
    return component_length > sizeof(suffix) - 1 &&
           strcmp(component + component_length - (sizeof(suffix) - 1), suffix) == 0;
}

static bool bi_valid_string(const char *value) {
    return value != NULL && value[0] != '\0' &&
           strnlen(value, BI_BOOTSTRAP_STRING_LIMIT) < BI_BOOTSTRAP_STRING_LIMIT;
}

static bool bi_has_any_id(const char *mod_id) {
    for (uint32_t index = 0; index < g_record_count; index++) {
        const BIModRegistration *registration = g_records[index].registration;
        if (registration != NULL && registration->descriptor.mod_id != NULL &&
            strcmp(registration->descriptor.mod_id, mod_id) == 0) {
            return true;
        }
    }
    return false;
}

static BIModResult bi_activate_record(BIModLoadedRecord *record) {
    if (record == NULL || record->registration == NULL || record->active) {
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    const BIModCallbacks *callbacks = &record->registration->callbacks;
    void *mod_state = NULL;
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_INFO, "event=mod.load.begin");\n    BIModResult result = callbacks->load(&record->instance, &g_host_api, &mod_state);\n    os_log_with_type(OS_LOG_DEFAULT, result == BI_MOD_OK ? OS_LOG_TYPE_INFO : OS_LOG_TYPE_ERROR, "event=mod.load.%{public}s", result == BI_MOD_OK ? "success" : "failed");
    if (result != BI_MOD_OK) {
        bi_set_last_error("MOD load callback returned an error");
        if (mod_state != NULL) callbacks->unload(&record->instance, mod_state);
        return result;
    }
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_INFO, "event=mod.enable.begin");\n    result = callbacks->enable(&record->instance, mod_state);\n    os_log_with_type(OS_LOG_DEFAULT, result == BI_MOD_OK ? OS_LOG_TYPE_INFO : OS_LOG_TYPE_ERROR, "event=mod.enable.%{public}s", result == BI_MOD_OK ? "success" : "failed");
    if (result != BI_MOD_OK) {
        bi_set_last_error("MOD enable callback returned an error");
        callbacks->unload(&record->instance, mod_state);
        return result;
    }
    record->mod_state = mod_state;
    record->active = true;
    bi_host_log(&g_host_context, 2, "Native MOD Framework loaded and enabled");
    return BI_MOD_OK;
}

static void bi_disable_record(BIModLoadedRecord *record) {
    if (record == NULL || !record->active || record->registration == NULL) return;
    const BIModCallbacks *callbacks = &record->registration->callbacks;
    callbacks->disable(&record->instance, record->mod_state);
    callbacks->unload(&record->instance, record->mod_state);
    record->mod_state = NULL;
    record->active = false;
}

static BIModResult bi_load_framework(BIModFrameworkURL frameworkURL) {
    if (frameworkURL == NULL) {
        bi_set_last_error("Framework URL argument is NULL");
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    CFBundleRef main_bundle = CFBundleGetMainBundle();
    if (main_bundle == NULL) return BI_MOD_ERROR_INITIALIZATION;

    /* Embedded iOS frameworks live in <App>.app/Frameworks, not
       <App>.app/Contents/Frameworks or a macOS-style PrivateFrameworks folder. */
    CFURLRef main_bundle_url = CFBundleCopyBundleURL(main_bundle);
    if (main_bundle_url == NULL) return BI_MOD_ERROR_INITIALIZATION;
    CFURLRef frameworks_url = CFURLCreateCopyAppendingPathComponent(
        kCFAllocatorDefault, main_bundle_url, CFSTR("Frameworks"), true);
    CFRelease(main_bundle_url);
    if (frameworks_url == NULL) return BI_MOD_ERROR_INITIALIZATION;

    char frameworks_path[PATH_MAX];
    char candidate_path[PATH_MAX];
    bool paths_ok = bi_copy_url_path(frameworks_url, frameworks_path, sizeof(frameworks_path)) &&
                    bi_copy_url_path(frameworkURL, candidate_path, sizeof(candidate_path));
    CFRelease(frameworks_url);
    if (!paths_ok) {
        bi_set_last_error("Could not resolve Frameworks or candidate URL path");
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    if (!bi_is_direct_framework_child(frameworks_path, candidate_path)) {
        bi_set_last_error("Candidate is not a direct .framework child of the app Frameworks directory");
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    struct stat item_stat;
    if (lstat(candidate_path, &item_stat) != 0 ||
        !S_ISDIR(item_stat.st_mode) || S_ISLNK(item_stat.st_mode)) {
        bi_set_last_error("Framework path is missing, not a directory, or is a symlink");
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    /* Re-enable a previously disabled MOD without replacing its retained bundle mapping. */
    for (uint32_t index = 0; index < g_record_count; index++) {
        BIModLoadedRecord *record = &g_records[index];
        if (record->framework_url != NULL && CFEqual(record->framework_url, frameworkURL)) {
            if (record->active) {
                bi_set_last_error("Framework is already loaded and active");
                return BI_MOD_ERROR_INVALID_ARGUMENT;
            }
            return bi_activate_record(record);
        }
    }

    if (g_record_count >= BI_BOOTSTRAP_MAX_MODS) return BI_MOD_ERROR_INITIALIZATION;

    CFBundleRef bundle = CFBundleCreate(kCFAllocatorDefault, frameworkURL);
    if (bundle == NULL) return BI_MOD_ERROR_INITIALIZATION;
    /* Function lookup loads the executable when needed and keeps bundle lifetime explicit. */
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_INFO, "event=framework.lookup.begin");\n    void *symbol = CFBundleGetFunctionPointerForName(bundle, CFSTR("BIModGetRegistration"));\n    os_log_with_type(OS_LOG_DEFAULT, symbol ? OS_LOG_TYPE_INFO : OS_LOG_TYPE_ERROR, "event=framework.lookup.%{public}s", symbol ? "success" : "failed");
    if (symbol == NULL) {
        bi_set_last_error("BIModGetRegistration export was not found in Framework executable");
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    typedef const BIModRegistration *(*BIModGetRegistrationFunction)(void);
    BIModGetRegistrationFunction get_registration = (BIModGetRegistrationFunction)symbol;
    const BIModRegistration *registration = get_registration();
    if (registration == NULL || registration->struct_size < sizeof(BIModRegistration)) {
        bi_set_last_error("Registration pointer is NULL or registration struct is too small");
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
        bi_set_last_error("Descriptor/callback struct size, strings, or required callback validation failed");
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    if (!bi_valid_mod_id(descriptor->mod_id)) {
        bi_set_last_error("MOD ID format is invalid");
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    if (!bi_bundle_identifier_matches(bundle, descriptor->mod_id)) {
        bi_set_last_error("Framework CFBundleIdentifier does not match descriptor mod_id");
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    if (descriptor->abi_major != BI_MOD_ABI_MAJOR ||
        descriptor->abi_minor > BI_MOD_ABI_MINOR) {
        CFRelease(bundle);
        return BI_MOD_ERROR_UNSUPPORTED_ABI;
    }
    if (bi_has_any_id(descriptor->mod_id)) {
        bi_set_last_error("A MOD with this mod_id is already registered");
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    BIModLoadedRecord *record = &g_records[g_record_count];
    memset(record, 0, sizeof(*record));
    record->bundle = bundle;
    record->framework_url = (CFURLRef)CFRetain(frameworkURL);
    record->registration = registration;
    record->instance.slot = g_record_count;
    record->instance.mod_id = descriptor->mod_id;

    BIModResult result = bi_activate_record(record);
    if (result != BI_MOD_OK) {
        CFRelease(record->framework_url);
        CFRelease(bundle);
        memset(record, 0, sizeof(*record));
        return result;
    }

    g_record_count++;
    return BI_MOD_OK;
}

BIModResult BIModBootstrapLoadFramework(BIModFrameworkURL frameworkURL) {
    /* Reject callback-driven reentrancy while a registry mutation is in progress. */
    if (pthread_main_np() != 1) {
        bi_set_last_error("Loader must be called on the process main thread");
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    if (g_registry_mutating) {
        bi_set_last_error("Reentrant loader call rejected during a MOD callback");
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    bi_set_last_error("Load started");
    g_registry_mutating = true;
    BIModResult result = bi_load_framework(frameworkURL);
    g_registry_mutating = false;
    if (result == BI_MOD_OK) bi_set_last_error("MOD loaded and enabled successfully");
    return result;
}

void BIModBootstrapDisableAll(void) {
    if (pthread_main_np() != 1 || g_registry_mutating) return;
    g_registry_mutating = true;
    for (uint32_t index = g_record_count; index > 0; index--) {
        bi_disable_record(&g_records[index - 1]);
    }
    g_registry_mutating = false;
}

BIModResult BIModBootstrapLoadFrameworks(const BIModFrameworkURL *frameworkURLs,
                                         uint32_t count) {
    /* Check before reading the shared registry snapshot below. */
    if (pthread_main_np() != 1 || g_registry_mutating) return BI_MOD_ERROR_INVALID_ARGUMENT;
    if (frameworkURLs == NULL || count == 0 || count > BI_BOOTSTRAP_MAX_MODS) {
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    g_registry_mutating = true;
    const uint32_t original_count = g_record_count;
    bool was_active[BI_BOOTSTRAP_MAX_MODS] = { false };
    for (uint32_t index = 0; index < original_count; index++) {
        was_active[index] = g_records[index].active;
    }

    for (uint32_t index = 0; index < count; index++) {
        BIModResult result = bi_load_framework(frameworkURLs[index]);
        if (result == BI_MOD_OK) continue;

        /* First deactivate records that were enabled by this transaction. */
        for (uint32_t rollback = g_record_count; rollback > 0; rollback--) {
            uint32_t slot = rollback - 1;
            if (!was_active[slot] && g_records[slot].active) {
                bi_disable_record(&g_records[slot]);
            }
        }

        /* Then release only records appended by this failed batch. */
        while (g_record_count > original_count) {
            BIModLoadedRecord *record = &g_records[g_record_count - 1];
            if (record->active) bi_disable_record(record);
            if (record->framework_url != NULL) CFRelease(record->framework_url);
            if (record->bundle != NULL) CFRelease(record->bundle);
            memset(record, 0, sizeof(*record));
            g_record_count--;
        }
        g_registry_mutating = false;
        bi_set_last_error("MOD batch failed; newly appended registry records were rolled back");
        return result;
    }
    g_registry_mutating = false;
    return BI_MOD_OK;
}

static bool bi_valid_mod_id(const char *value) {
    if (!bi_valid_string(value) || strnlen(value, 129u) > 128u) return false;
    bool previous_separator = true;
    bool has_separator = false;
    for (const char *cursor = value; *cursor != '\0'; cursor++) {
        char c = *cursor;
        bool alpha_numeric = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
        if (alpha_numeric) {
            previous_separator = false;
            continue;
        }
        if ((c == '.' || c == '-') && !previous_separator && cursor[1] != '\0') {
            previous_separator = true;
            has_separator = true;
            continue;
        }
        return false;
    }
    return has_separator && !previous_separator;
}

static bool bi_find_framework_for_mod_id(CFURLRef frameworks_url,
                                         const char *mod_id,
                                         CFURLRef *matched_url) {
    if (frameworks_url == NULL || !bi_valid_mod_id(mod_id) || matched_url == NULL) return false;
    *matched_url = NULL;

    char frameworks_path[PATH_MAX];
    if (!bi_copy_url_path(frameworks_url, frameworks_path, sizeof(frameworks_path))) return false;
    DIR *directory = opendir(frameworks_path);
    if (directory == NULL) return false;

    CFStringRef expected_identifier = CFStringCreateWithCString(
        kCFAllocatorDefault, mod_id, kCFStringEncodingUTF8
    );
    if (expected_identifier == NULL) {
        closedir(directory);
        return false;
    }

    bool found = false;
    bool ambiguous = false;
    struct dirent *entry = NULL;
    while ((entry = readdir(directory)) != NULL) {
        const char *name = entry->d_name;
        size_t name_length = strlen(name);
        const char suffix[] = ".framework";
        if (name_length <= sizeof(suffix) - 1 ||
            strcmp(name + name_length - (sizeof(suffix) - 1), suffix) != 0) {
            continue;
        }

        char candidate_path[PATH_MAX];
        int written = snprintf(candidate_path, sizeof(candidate_path), "%s/%s", frameworks_path, name);
        if (written <= 0 || (size_t)written >= sizeof(candidate_path)) continue;

        struct stat item_stat;
        if (lstat(candidate_path, &item_stat) != 0 ||
            !S_ISDIR(item_stat.st_mode) || S_ISLNK(item_stat.st_mode)) {
            continue;
        }

        CFURLRef candidate_url = CFURLCreateFromFileSystemRepresentation(
            kCFAllocatorDefault, (const UInt8 *)candidate_path,
            (CFIndex)strlen(candidate_path), true
        );
        if (candidate_url == NULL) continue;

        CFBundleRef candidate_bundle = CFBundleCreate(kCFAllocatorDefault, candidate_url);
        if (candidate_bundle != NULL) {
            CFStringRef candidate_identifier = CFBundleGetIdentifier(candidate_bundle);
            bool matches_identifier = candidate_identifier != NULL &&
                CFStringCompare(candidate_identifier, expected_identifier, 0) == kCFCompareEqualTo;
            CFRelease(candidate_bundle);
            if (matches_identifier) {
                if (*matched_url != NULL) {
                    CFRelease(*matched_url);
                    CFRelease(candidate_url);
                    *matched_url = NULL;
                    found = false;
                    ambiguous = true;
                    break;
                }
                *matched_url = candidate_url;
                found = true;
                continue;
            }
        }
        CFRelease(candidate_url);
    }

    CFRelease(expected_identifier);
    closedir(directory);
    return found && !ambiguous;
}

static void bi_load_startup_mods(void) {
    CFBundleRef main_bundle = CFBundleGetMainBundle();
    if (main_bundle == NULL) return;

    CFURLRef order_url = CFBundleCopyResourceURL(
        main_bundle, CFSTR("load-order"), CFSTR("txt"), CFSTR("BedrockIOSMods")
    );
    if (order_url == NULL) {
        bi_host_log(&g_host_context, 1, "No embedded MOD load-order file; starting without native MODs");
        return;
    }

    char order_path[PATH_MAX];
    if (!bi_copy_url_path(order_url, order_path, sizeof(order_path))) {
        CFRelease(order_url);
        bi_host_log(&g_host_context, 0, "Could not resolve embedded MOD load-order path");
        return;
    }
    CFRelease(order_url);

    struct stat order_stat;
    if (lstat(order_path, &order_stat) != 0 ||
        !S_ISREG(order_stat.st_mode) || S_ISLNK(order_stat.st_mode) ||
        order_stat.st_size < 0 ||
        (uint64_t)order_stat.st_size > BI_BOOTSTRAP_MAX_LOAD_ORDER_BYTES) {
        bi_host_log(&g_host_context, 0, "Embedded MOD load-order file is not a safe regular file");
        return;
    }

    FILE *file = fopen(order_path, "r");
    if (file == NULL) {
        bi_host_log(&g_host_context, 0, "Could not open embedded MOD load-order file");
        return;
    }

    CFURLRef frameworks_url = bi_copy_app_frameworks_url(main_bundle);
    if (frameworks_url == NULL) {
        fclose(file);
        bi_host_log(&g_host_context, 0, "event=frameworks.resolve.failed App Frameworks directory is unavailable");
        return;
    }

    CFURLRef framework_urls[BI_BOOTSTRAP_MAX_MODS] = { NULL };
    char mod_ids[BI_BOOTSTRAP_MAX_MODS][BI_BOOTSTRAP_STRING_LIMIT];
    uint32_t mod_count = 0;
    bool valid = true;
    char line[BI_BOOTSTRAP_STRING_LIMIT];

    while (fgets(line, sizeof(line), file) != NULL) {
        size_t length = strlen(line);
        if (length > 0 && line[length - 1] != '\n' && !feof(file)) {
            valid = false;
            break;
        }
        while (length > 0 && (line[length - 1] == '\n' || line[length - 1] == '\r')) {
            line[--length] = '\0';
        }
        if (length == 0) continue;
        if (mod_count >= BI_BOOTSTRAP_MAX_MODS || !bi_valid_mod_id(line)) {
            valid = false;
            break;
        }
        for (uint32_t index = 0; index < mod_count; index++) {
            if (strcmp(mod_ids[index], line) == 0) valid = false;
        }
        if (!valid) break;

        CFURLRef framework_url = NULL;
        if (!bi_find_framework_for_mod_id(frameworks_url, line, &framework_url)) {
            bi_host_log(&g_host_context, 0, "Enabled MOD has no matching embedded Framework");
            valid = false;
            break;
        }
        memcpy(mod_ids[mod_count], line, length + 1);
        framework_urls[mod_count] = framework_url;
        mod_count++;
    }

    if (ferror(file)) valid = false;
    fclose(file);
    CFRelease(frameworks_url);

    if (valid && mod_count > 0) {
        BIModResult result = BIModBootstrapLoadFrameworks(framework_urls, mod_count);
        if (result != BI_MOD_OK) {
            bi_host_log(&g_host_context, 0, "Native MOD startup sequence failed and was rolled back");
            valid = false;
        }
    } else if (valid) {
        bi_host_log(&g_host_context, 1, "Embedded MOD load order is empty");
    }

    for (uint32_t index = 0; index < mod_count; index++) {
        if (framework_urls[index] != NULL) CFRelease(framework_urls[index]);
    }
    if (!valid) {
        bi_host_log(&g_host_context, 0, "Native MOD startup configuration rejected");
    }
}

const char *BIModBootstrapLastErrorMessage(void) {
    return g_last_error;
}

uint32_t BIModBootstrapLoadedCount(void) {
    if (pthread_main_np() != 1) return 0;
    uint32_t active_count = 0;
    for (uint32_t index = 0; index < g_record_count; index++) {
        if (g_records[index].active) active_count++;
    }
    return active_count;
}

static void bi_load_startup_mods_on_main_queue(void *context) {
    (void)context;
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_INFO, "event=bootstrap.main_queue.reached");\n    bi_load_startup_mods();
}

__attribute__((constructor))
static void bi_bootstrap_constructor(void) {
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_INFO, "event=bootstrap.constructor.reached");
    /*
     * Do not resolve or load MOD Frameworks while dyld is running image
     * constructors. Defer bundle loading until the main queue can execute,
     * avoiding loader reentrancy during process image initialization.
     */
    dispatch_async_f(dispatch_get_main_queue(), NULL, bi_load_startup_mods_on_main_queue);
}

#else

BIModResult BIModBootstrapLoadFramework(BIModFrameworkURL frameworkURL) {
    (void)frameworkURL;
    return BI_MOD_ERROR_INITIALIZATION;
}

BIModResult BIModBootstrapLoadFrameworks(const BIModFrameworkURL *frameworkURLs, uint32_t count) {
    (void)frameworkURLs;
    (void)count;
    return BI_MOD_ERROR_INITIALIZATION;
}

void BIModBootstrapDisableAll(void) {}
uint32_t BIModBootstrapLoadedCount(void) { return 0; }
const char *BIModBootstrapLastErrorMessage(void) { return "Bootstrap is unavailable on this platform"; }

#endif
