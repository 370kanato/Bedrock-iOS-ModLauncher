#include "BIBootstrap.h"

#if defined(__APPLE__)

#include <dirent.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <os/log.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define BI_BOOTSTRAP_MAX_MODS 32u
#define BI_BOOTSTRAP_STRING_LIMIT 256u
#define BI_BOOTSTRAP_MAX_LOAD_ORDER_BYTES 8192

#define BI_BOOTSTRAP_MAX_FAILURES 32u

typedef struct BIFailureRecord {
    char mod_id[BI_BOOTSTRAP_STRING_LIMIT];
    uint32_t stage;
    int32_t result;
} BIFailureRecord;

static BIFailureRecord g_failures[BI_BOOTSTRAP_MAX_FAILURES];
static uint32_t g_failure_count = 0;

static void bi_record_failure(const char *mod_id, uint32_t stage, BIModResult result) {
    if (g_failure_count >= BI_BOOTSTRAP_MAX_FAILURES) return;
    BIFailureRecord *failure = &g_failures[g_failure_count++];
    const char *value = (mod_id != NULL && mod_id[0] != '\0') ? mod_id : "<activation-config>";
    size_t length = strnlen(value, BI_BOOTSTRAP_STRING_LIMIT - 1);
    memcpy(failure->mod_id, value, length);
    failure->mod_id[length] = '\0';
    failure->stage = stage;
    failure->result = (int32_t)result;
}

static void bi_record_framework_failure(CFURLRef framework_url, uint32_t stage, BIModResult result) {
    char identifier[BI_BOOTSTRAP_STRING_LIMIT] = {0};
    CFBundleRef bundle = framework_url != NULL
        ? CFBundleCreate(kCFAllocatorDefault, framework_url) : NULL;
    if (bundle != NULL) {
        CFStringRef value = CFBundleGetIdentifier(bundle);
        if (value != NULL) {
            (void)CFStringGetCString(value, identifier, sizeof(identifier), kCFStringEncodingUTF8);
        }
        CFRelease(bundle);
    }
    bi_record_failure(identifier[0] != '\0' ? identifier : NULL, stage, result);
}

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

static bool bi_valid_mod_id(const char *value);

static bool bi_framework_info_identifier_matches(CFURLRef framework_url,
                                                       CFStringRef expected_identifier);

static void bi_host_log(void *user_data, int level, const char *message) {
    (void)user_data;
    if (message == NULL) return;

    os_log_type_t type = OS_LOG_TYPE_DEFAULT;
    if (level <= 0) type = OS_LOG_TYPE_ERROR;
    else if (level == 1) type = OS_LOG_TYPE_INFO;
    else if (level >= 3) type = OS_LOG_TYPE_DEBUG;

    os_log_with_type(OS_LOG_DEFAULT, type, "%{public}s", message);
}

static char g_host_app_version[64];
static pthread_once_t g_host_app_version_once = PTHREAD_ONCE_INIT;

static void bi_initialize_host_app_version(void) {
    CFBundleRef main_bundle = CFBundleGetMainBundle();
    if (main_bundle == NULL) return;

    /* This is bundle metadata only, not an executable fingerprint. */
    CFTypeRef value = CFBundleGetValueForInfoDictionaryKey(
        main_bundle, CFSTR("CFBundleShortVersionString")
    );
    if (value == NULL || CFGetTypeID(value) != CFStringGetTypeID()) {
        value = CFBundleGetValueForInfoDictionaryKey(
            main_bundle, CFSTR("CFBundleVersion")
        );
    }
    if (value != NULL && CFGetTypeID(value) == CFStringGetTypeID()) {
        (void)CFStringGetCString(
            (CFStringRef)value, g_host_app_version,
            sizeof(g_host_app_version), kCFStringEncodingUTF8
        );
    }
}

static const char *bi_host_app_version(void *user_data) {
    (void)user_data;
    if (pthread_once(&g_host_app_version_once, bi_initialize_host_app_version) != 0 ||
        g_host_app_version[0] == '\0') {
        return NULL;
    }
    return g_host_app_version;
}

static char g_minecraft_game_version[BI_BOOTSTRAP_STRING_LIMIT];
static pthread_once_t g_minecraft_game_version_once = PTHREAD_ONCE_INIT;

static void bi_initialize_minecraft_game_version(void) {
    CFBundleRef main_bundle = CFBundleGetMainBundle();
    if (main_bundle == NULL) return;
    CFTypeRef value = CFBundleGetValueForInfoDictionaryKey(
        main_bundle, CFSTR("BeModMinecraftVersion")
    );
    if (value == NULL || CFGetTypeID(value) != CFStringGetTypeID()) return;
    char candidate[BI_BOOTSTRAP_STRING_LIMIT];
    if (!CFStringGetCString((CFStringRef)value, candidate, sizeof(candidate), kCFStringEncodingUTF8)) return;
    size_t length = strnlen(candidate, sizeof(candidate));
    if (length < 5 || length >= sizeof(candidate) || candidate[0] == '.' || candidate[length - 1] == '.') return;
    unsigned separators = 0;
    bool previous_dot = false;
    for (size_t index = 0; index < length; index++) {
        if (candidate[index] == '.') {
            if (previous_dot) return;
            previous_dot = true;
            separators++;
        } else if (candidate[index] >= '0' && candidate[index] <= '9') {
            previous_dot = false;
        } else {
            return;
        }
    }
    if (separators < 2) return;
    memcpy(g_minecraft_game_version, candidate, length + 1);
}

static const char *bi_host_game_version(void *user_data) {
    (void)user_data;
    if (pthread_once(&g_minecraft_game_version_once, bi_initialize_minecraft_game_version) != 0 ||
        g_minecraft_game_version[0] == '\0') {
        return NULL;
    }
    return g_minecraft_game_version;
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
    .get_host_app_version = bi_host_app_version,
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

static CFURLRef bi_copy_frameworks_url(CFBundleRef main_bundle) {
    if (main_bundle == NULL) return NULL;

    /*
     * iOS embeds third-party dynamic frameworks in <App>.app/Frameworks.
     * Prefer this concrete location; CFBundleCopyPrivateFrameworksURL can
     * resolve a different private-framework location on some bundle layouts.
     */
    CFURLRef bundle_url = CFBundleCopyBundleURL(main_bundle);
    if (bundle_url != NULL) {
        CFURLRef frameworks_url = CFURLCreateCopyAppendingPathComponent(
            kCFAllocatorDefault, bundle_url, CFSTR("Frameworks"), true
        );
        CFRelease(bundle_url);
        if (frameworks_url != NULL) {
            char path[PATH_MAX];
            struct stat st;
            if (bi_copy_url_path(frameworks_url, path, sizeof(path)) &&
                lstat(path, &st) == 0 && S_ISDIR(st.st_mode) && !S_ISLNK(st.st_mode)) {
                return frameworks_url;
            }
            CFRelease(frameworks_url);
        }
    }

    /* Fallback for host bundle layouts that expose only the private URL. */
    CFURLRef private_url = CFBundleCopyPrivateFrameworksURL(main_bundle);
    if (private_url != NULL) {
        char path[PATH_MAX];
        struct stat st;
        if (bi_copy_url_path(private_url, path, sizeof(path)) &&
            lstat(path, &st) == 0 && S_ISDIR(st.st_mode) && !S_ISLNK(st.st_mode)) {
            return private_url;
        }
        CFRelease(private_url);
    }
    return NULL;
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
    BIModResult result = callbacks->load(&record->instance, &g_host_api, &mod_state);
    if (result != BI_MOD_OK) {
        if (mod_state != NULL) callbacks->unload(&record->instance, mod_state);
        return result;
    }
    result = callbacks->enable(&record->instance, mod_state);
    if (result != BI_MOD_OK) {
        /*
         * enable() may have installed only part of its resources before failing.
         * The ABI contract requires disable() to be safe after any enable()
         * attempt and to roll back partial activation before state is unloaded.
         */
        callbacks->disable(&record->instance, mod_state);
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

static BIModResult bi_load_framework(BIModFrameworkURL frameworkURL, uint32_t *failure_stage) {
    if (failure_stage != NULL) *failure_stage = BI_MOD_FAILURE_STAGE_LOAD;
    if (frameworkURL == NULL) return BI_MOD_ERROR_INVALID_ARGUMENT;

    CFBundleRef main_bundle = CFBundleGetMainBundle();
    if (main_bundle == NULL) return BI_MOD_ERROR_INITIALIZATION;

    CFURLRef frameworks_url = bi_copy_frameworks_url(main_bundle);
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

    /* Re-enable a previously disabled MOD without replacing its retained bundle mapping. */
    for (uint32_t index = 0; index < g_record_count; index++) {
        BIModLoadedRecord *record = &g_records[index];
        if (record->framework_url != NULL && CFEqual(record->framework_url, frameworkURL)) {
            if (record->active) return BI_MOD_ERROR_INVALID_ARGUMENT;
            return bi_activate_record(record);
        }
    }

    if (g_record_count >= BI_BOOTSTRAP_MAX_MODS) return BI_MOD_ERROR_INITIALIZATION;

    CFBundleRef bundle = CFBundleCreate(kCFAllocatorDefault, frameworkURL);
    if (bundle == NULL) return BI_MOD_ERROR_INITIALIZATION;

    /*
     * Load explicitly so a dyld/signature failure is reported at a distinct
     * stage instead of being collapsed into a missing registration symbol.
     * The bundle is retained for every successful record and released on failure.
     */
    if (failure_stage != NULL) *failure_stage = BI_MOD_FAILURE_STAGE_EXECUTABLE_LOAD;
    CFErrorRef load_error = NULL;
    if (!CFBundleLoadExecutableAndReturnError(bundle, &load_error)) {
        if (load_error != NULL) CFRelease(load_error);
        CFRelease(bundle);
        return BI_MOD_ERROR_INITIALIZATION;
    }
    if (load_error != NULL) CFRelease(load_error);

    if (failure_stage != NULL) *failure_stage = BI_MOD_FAILURE_STAGE_REGISTRATION;
    void *symbol = CFBundleGetFunctionPointerForName(bundle, CFSTR("BIModGetRegistration"));
    if (symbol == NULL) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    typedef const BIModRegistration *(*BIModGetRegistrationFunction)(void);
    BIModGetRegistrationFunction get_registration = (BIModGetRegistrationFunction)symbol;
    const BIModRegistration *registration = get_registration();
    if (registration == NULL ||
        registration->struct_size < offsetof(BIModRegistration, callbacks) +
                                    sizeof(registration->callbacks)) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    const BIModDescriptor *descriptor = &registration->descriptor;
    const BIModCallbacks *callbacks = &registration->callbacks;
    if (descriptor->struct_size < offsetof(BIModDescriptor, display_name) +
                                  sizeof(descriptor->display_name) ||
        callbacks->struct_size < offsetof(BIModCallbacks, unload) +
                                 sizeof(callbacks->unload) ||
        !bi_valid_string(descriptor->mod_id) ||
        !bi_valid_string(descriptor->version) ||
        !bi_valid_string(descriptor->display_name) ||
        callbacks->load == NULL || callbacks->enable == NULL ||
        callbacks->disable == NULL || callbacks->unload == NULL) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    CFStringRef expected_identifier = CFStringCreateWithCString(
        kCFAllocatorDefault, descriptor->mod_id, kCFStringEncodingUTF8
    );
    bool identifier_matches = expected_identifier != NULL &&
        bi_framework_info_identifier_matches(frameworkURL, expected_identifier);
    if (expected_identifier != NULL) CFRelease(expected_identifier);
    if (!bi_valid_mod_id(descriptor->mod_id) || !identifier_matches) {
        CFRelease(bundle);
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }

    if (descriptor->abi_major != BI_MOD_ABI_MAJOR ||
        descriptor->abi_minor > BI_MOD_ABI_MINOR) {
        CFRelease(bundle);
        return BI_MOD_ERROR_UNSUPPORTED_ABI;
    }
    if (bi_has_any_id(descriptor->mod_id)) {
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
    if (pthread_main_np() != 1 || g_registry_mutating) return BI_MOD_ERROR_INVALID_ARGUMENT;
    g_registry_mutating = true;
    uint32_t failure_stage = BI_MOD_FAILURE_STAGE_LOAD;
    BIModResult result = bi_load_framework(frameworkURL, &failure_stage);
    if (result != BI_MOD_OK) bi_record_framework_failure(frameworkURL, failure_stage, result);
    g_registry_mutating = false;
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
    const uint32_t initial_count = g_record_count;
    bool was_active[BI_BOOTSTRAP_MAX_MODS] = { false };
    for (uint32_t index = 0; index < initial_count; index++) {
        was_active[index] = g_records[index].active;
    }

    for (uint32_t index = 0; index < count; index++) {
        uint32_t failure_stage = BI_MOD_FAILURE_STAGE_LOAD;
        BIModResult result = bi_load_framework(frameworkURLs[index], &failure_stage);
        if (result == BI_MOD_OK) continue;

        bi_record_framework_failure(frameworkURLs[index], failure_stage, result);

        /* Restore pre-transaction records to their original active state. */
        for (uint32_t rollback = initial_count; rollback > 0; rollback--) {
            uint32_t slot = rollback - 1;
            if (!was_active[slot] && g_records[slot].active) {
                bi_disable_record(&g_records[slot]);
            }
        }

        /* Completely discard records created by this failed transaction. */
        for (uint32_t rollback = g_record_count; rollback > initial_count; rollback--) {
            BIModLoadedRecord *record = &g_records[rollback - 1];
            bi_disable_record(record);
            if (record->framework_url != NULL) CFRelease(record->framework_url);
            if (record->bundle != NULL) CFRelease(record->bundle);
            memset(record, 0, sizeof(*record));
        }
        g_record_count = initial_count;
        g_registry_mutating = false;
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

static bool bi_framework_info_identifier_matches(CFURLRef framework_url,
                                                       CFStringRef expected_identifier) {
    if (framework_url == NULL || expected_identifier == NULL) return false;

    CFURLRef info_url = CFURLCreateCopyAppendingPathComponent(
        kCFAllocatorDefault, framework_url, CFSTR("Info.plist"), false
    );
    if (info_url == NULL) return false;

    char info_path[PATH_MAX];
    bool path_ok = bi_copy_url_path(info_url, info_path, sizeof(info_path));
    CFRelease(info_url);
    if (!path_ok) return false;

    int descriptor = open(info_path, O_RDONLY | O_NOFOLLOW);
    if (descriptor < 0) return false;

    struct stat info_stat;
    if (fstat(descriptor, &info_stat) != 0 || !S_ISREG(info_stat.st_mode) ||
        info_stat.st_size <= 0 || info_stat.st_size > 1024 * 1024) {
        close(descriptor);
        return false;
    }

    size_t length = (size_t)info_stat.st_size;
    UInt8 *bytes = (UInt8 *)malloc(length);
    if (bytes == NULL) {
        close(descriptor);
        return false;
    }

    size_t offset = 0;
    while (offset < length) {
        ssize_t count = read(descriptor, bytes + offset, length - offset);
        if (count <= 0) {
            free(bytes);
            close(descriptor);
            return false;
        }
        offset += (size_t)count;
    }
    close(descriptor);

    CFDataRef data = CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)length);
    free(bytes);
    if (data == NULL) return false;

    CFErrorRef error = NULL;
    CFPropertyListRef property_list = CFPropertyListCreateWithData(
        kCFAllocatorDefault, data, kCFPropertyListImmutable, NULL, &error
    );
    CFRelease(data);
    if (error != NULL) CFRelease(error);
    if (property_list == NULL) return false;

    bool matches = false;
    if (CFGetTypeID(property_list) == CFDictionaryGetTypeID()) {
        CFDictionaryRef dictionary = (CFDictionaryRef)property_list;
        CFTypeRef identifier = CFDictionaryGetValue(dictionary, CFSTR("CFBundleIdentifier"));
        matches = identifier != NULL &&
                  CFGetTypeID(identifier) == CFStringGetTypeID() &&
                  CFStringCompare((CFStringRef)identifier, expected_identifier, 0) == kCFCompareEqualTo;
    }
    CFRelease(property_list);
    return matches;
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

        /*
         * Read the on-disk Info.plist directly for discovery. CFBundleGetIdentifier
         * may return NULL for an embedded framework before dyld has resolved it,
         * even though the same framework's plist is readable by the ModMenu.
         * CFBundleCreate remains the authoritative runtime load step below.
         */
        if (bi_framework_info_identifier_matches(candidate_url, expected_identifier)) {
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
        CFRelease(candidate_url);
    }

    CFRelease(expected_identifier);
    closedir(directory);
    return found && !ambiguous;
}

#define BI_STARTUP_PENDING_FILE "bootstrap-startup-pending.txt"
#define BI_STARTUP_RECOVERY_FILE "bootstrap-startup-recovery.txt"
#define BI_SELECTION_PENDING_FILE "bootstrap-selection-pending.txt"
#define BI_STARTUP_STATE_MAX_BYTES (BI_BOOTSTRAP_MAX_LOAD_ORDER_BYTES + 128u)

static bool bi_startup_state_path(const char *name, char *path, size_t capacity) {
    const char *home = getenv("HOME");
    if (home == NULL || home[0] == '\0' || name == NULL || path == NULL || capacity == 0) return false;
    char directory[PATH_MAX];
    int written = snprintf(directory, sizeof(directory), "%s/Documents/BedrockIOSMods", home);
    if (written <= 0 || (size_t)written >= sizeof(directory)) return false;
    if (mkdir(directory, 0700) != 0 && errno != EEXIST) return false;

    struct stat directory_stat;
    if (lstat(directory, &directory_stat) != 0 ||
        !S_ISDIR(directory_stat.st_mode) || S_ISLNK(directory_stat.st_mode) ||
        (directory_stat.st_mode & 077) != 0) {
        return false;
    }
    written = snprintf(path, capacity, "%s/%s", directory, name);
    return written > 0 && (size_t)written < capacity;
}

static bool bi_startup_state_exists(const char *name, bool *unsafe) {
    if (unsafe != NULL) *unsafe = false;
    char path[PATH_MAX];
    if (!bi_startup_state_path(name, path, sizeof(path))) {
        if (unsafe != NULL) *unsafe = true;
        return false;
    }
    struct stat item_stat;
    if (lstat(path, &item_stat) != 0) {
        if (errno != ENOENT && unsafe != NULL) *unsafe = true;
        return false;
    }
    if (!S_ISREG(item_stat.st_mode) || S_ISLNK(item_stat.st_mode) ||
        item_stat.st_size < 0 || (uint64_t)item_stat.st_size > (uint64_t)BI_STARTUP_STATE_MAX_BYTES) {
        if (unsafe != NULL) *unsafe = true;
    }
    return true;
}

static bool bi_write_startup_state(const char *name, const char *contents) {
    if (contents == NULL) return false;
    char path[PATH_MAX];
    if (!bi_startup_state_path(name, path, sizeof(path))) return false;

    struct stat existing_stat;
    if (lstat(path, &existing_stat) == 0) {
        if (!S_ISREG(existing_stat.st_mode) || S_ISLNK(existing_stat.st_mode)) return false;
    } else if (errno != ENOENT) {
        return false;
    }

    char temporary[PATH_MAX];
    int written = snprintf(temporary, sizeof(temporary), "%s.tmp.XXXXXX", path);
    if (written <= 0 || (size_t)written >= sizeof(temporary)) return false;
    int descriptor = mkstemp(temporary);
    if (descriptor < 0) return false;

    bool ok = fchmod(descriptor, 0600) == 0;
    size_t length = strnlen(contents, BI_STARTUP_STATE_MAX_BYTES + 1u);
    if (length > BI_STARTUP_STATE_MAX_BYTES) ok = false;
    size_t offset = 0;
    while (ok && offset < length) {
        ssize_t count = write(descriptor, contents + offset, length - offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { ok = false; break; }
        offset += (size_t)count;
    }
    if (ok && fsync(descriptor) != 0) ok = false;
    if (close(descriptor) != 0) ok = false;
    if (ok && rename(temporary, path) != 0) ok = false;
    if (!ok) (void)unlink(temporary);
    return ok;
}

static bool bi_remove_startup_state(const char *name) {
    char path[PATH_MAX];
    if (!bi_startup_state_path(name, path, sizeof(path))) return false;
    struct stat item_stat;
    if (lstat(path, &item_stat) != 0) return errno == ENOENT;
    if (!S_ISREG(item_stat.st_mode) || S_ISLNK(item_stat.st_mode)) return false;
    return unlink(path) == 0 || errno == ENOENT;
}

static bool bi_enter_startup_recovery_safe_mode(void) {
    bool pending_unsafe = false;
    bool recovery_unsafe = false;
    bool selection_unsafe = false;
    bool pending = bi_startup_state_exists(BI_STARTUP_PENDING_FILE, &pending_unsafe);
    bool recovery = bi_startup_state_exists(BI_STARTUP_RECOVERY_FILE, &recovery_unsafe);
    bool selection_pending = bi_startup_state_exists(BI_SELECTION_PENDING_FILE, &selection_unsafe);

    if (pending_unsafe || recovery_unsafe || selection_unsafe) {
        bi_write_bootstrap_status("STARTUP_RECOVERY_STATE_UNSAFE_MODS_SKIPPED");
        bi_host_log(&g_host_context, 0, "Startup or selection recovery state is unsafe; native MODs are skipped");
        return true;
    }

    if (pending) {
        bi_write_bootstrap_status("STARTUP_RECOVERY_STATE_UNSAFE_MODS_SKIPPED");
        bi_host_log(&g_host_context, 0, "Startup recovery state is unsafe; native MODs are skipped");
        return true;
    }
    if (pending) {
        if (!recovery && !bi_write_startup_state(
                BI_STARTUP_RECOVERY_FILE,
                "BEMOD_STARTUP_RECOVERY_V1\nPrevious native MOD startup did not finish.\n")) {
            bi_write_bootstrap_status("STARTUP_RECOVERY_MARKER_WRITE_FAILED_MODS_SKIPPED");
            bi_host_log(&g_host_context, 0, "Could not persist startup recovery state; native MODs are skipped");
            return true;
        }
        if (!bi_remove_startup_state(BI_STARTUP_PENDING_FILE)) {
            bi_write_bootstrap_status("STARTUP_PENDING_MARKER_CLEAR_FAILED_MODS_SKIPPED");
            return true;
        }
        recovery = true;
        bi_write_bootstrap_status("PREVIOUS_STARTUP_INCOMPLETE_SAFE_MODE");
    }
    if (selection_pending) {
        bi_write_bootstrap_status("SELECTION_TRANSACTION_INCOMPLETE_MODS_SKIPPED");
        bi_host_log(&g_host_context, 1, "Native MOD selection transaction is incomplete; native MODs are skipped until ModMenu repairs it");
        return true;
    }
    if (recovery) {
        bi_write_bootstrap_status("STARTUP_RECOVERY_SAFE_MODE");
        bi_host_log(&g_host_context, 1, "Native MODs are skipped until startup recovery is resolved in ModMenu");
        return true;
    }
    return false;
}

static bool bi_write_startup_pending(char mod_ids[][BI_BOOTSTRAP_STRING_LIMIT],
                                     uint32_t count) {
    char contents[BI_STARTUP_STATE_MAX_BYTES + 1u];
    size_t used = (size_t)snprintf(contents, sizeof(contents), "BEMOD_STARTUP_PENDING_V1\n");
    if (used >= sizeof(contents)) return false;
    for (uint32_t index = 0; index < count; index++) {
        size_t length = strnlen(mod_ids[index], BI_BOOTSTRAP_STRING_LIMIT);
        if (length == 0 || length >= BI_BOOTSTRAP_STRING_LIMIT ||
            used + length + 1u >= sizeof(contents)) return false;
        memcpy(contents + used, mod_ids[index], length);
        used += length;
        contents[used++] = '\n';
        contents[used] = '\0';
    }
    return bi_write_startup_state(BI_STARTUP_PENDING_FILE, contents);
}

static void bi_load_startup_mods(void) {
    g_failure_count = 0;
    memset(g_failures, 0, sizeof(g_failures));
    if (bi_enter_startup_recovery_safe_mode()) {
        bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INITIALIZATION);
        return;
    }
    CFBundleRef main_bundle = CFBundleGetMainBundle();
    if (main_bundle == NULL) {
        bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INITIALIZATION);
        return;
    }

    /*
     * A user selection is a dependency-first plain-text list written atomically
     * by the embedded ModMenu. Missing means "use the signed IPA default";
     * an existing but unsafe/invalid file fails closed and never falls back.
     */
    FILE *file = NULL;
    const char *home = getenv("HOME");
    if (home != NULL && home[0] != '\0') {
        char activation_path[PATH_MAX];
        int written = snprintf(
            activation_path, sizeof(activation_path),
            "%s/Library/Application Support/BedrockIOSMods/activation-order.txt", home
        );
        if (written <= 0 || (size_t)written >= sizeof(activation_path)) {
            bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INVALID_ARGUMENT);
            bi_host_log(&g_host_context, 0, "User MOD activation path is too long");
            return;
        }

        int descriptor = open(activation_path, O_RDONLY | O_NOFOLLOW);
        if (descriptor >= 0) {
            struct stat activation_stat;
            if (fstat(descriptor, &activation_stat) != 0 ||
                !S_ISREG(activation_stat.st_mode) ||
                activation_stat.st_size < 0 ||
                (uint64_t)activation_stat.st_size > BI_BOOTSTRAP_MAX_LOAD_ORDER_BYTES) {
                close(descriptor);
                bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INVALID_ARGUMENT);
                bi_host_log(&g_host_context, 0, "User MOD activation order is not a safe regular file");
                return;
            }
            file = fdopen(descriptor, "r");
            if (file == NULL) {
                close(descriptor);
                bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INITIALIZATION);
                bi_host_log(&g_host_context, 0, "Could not open user MOD activation order stream");
                return;
            }
        } else if (errno != ENOENT) {
            bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INITIALIZATION);
            bi_host_log(&g_host_context, 0, "Could not safely open user MOD activation order");
            return;
        }
    }

    if (file == NULL) {
        CFURLRef order_url = CFBundleCopyResourceURL(
            main_bundle, CFSTR("load-order"), CFSTR("txt"), CFSTR("BedrockIOSMods")
        );
        if (order_url == NULL) {
            bi_host_log(&g_host_context, 1, "No user or embedded MOD load-order file; starting without native MODs");
            return;
        }

        char order_path[PATH_MAX];
        if (!bi_copy_url_path(order_url, order_path, sizeof(order_path))) {
            CFRelease(order_url);
            bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INITIALIZATION);
            bi_host_log(&g_host_context, 0, "Could not resolve embedded MOD load-order path");
            return;
        }
        CFRelease(order_url);

        struct stat order_stat;
        if (lstat(order_path, &order_stat) != 0 ||
            !S_ISREG(order_stat.st_mode) || S_ISLNK(order_stat.st_mode) ||
            order_stat.st_size < 0 ||
            (uint64_t)order_stat.st_size > BI_BOOTSTRAP_MAX_LOAD_ORDER_BYTES) {
            bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INVALID_ARGUMENT);
            bi_host_log(&g_host_context, 0, "Embedded MOD load-order file is not a safe regular file");
            return;
        }

        file = fopen(order_path, "r");
        if (file == NULL) {
            bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INITIALIZATION);
            bi_host_log(&g_host_context, 0, "Could not open embedded MOD load-order file");
            return;
        }
    }

    CFURLRef frameworks_url = bi_copy_frameworks_url(main_bundle);
    if (frameworks_url == NULL) {
        fclose(file);
        bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INITIALIZATION);
        bi_host_log(&g_host_context, 0, "App Frameworks directory is unavailable");
        return;
    }

    CFURLRef framework_urls[BI_BOOTSTRAP_MAX_MODS] = { NULL };
    char mod_ids[BI_BOOTSTRAP_MAX_MODS][BI_BOOTSTRAP_STRING_LIMIT];
    uint32_t mod_count = 0;
    char order_data[BI_BOOTSTRAP_MAX_LOAD_ORDER_BYTES + 1];
    size_t order_bytes = fread(order_data, 1, sizeof(order_data), file);
    bool valid = !ferror(file) &&
                 order_bytes <= BI_BOOTSTRAP_MAX_LOAD_ORDER_BYTES &&
                 memchr(order_data, '\0', order_bytes) == NULL;
    fclose(file);

    size_t offset = 0;
    while (valid && offset < order_bytes) {
        size_t line_end = offset;
        while (line_end < order_bytes && order_data[line_end] != '\n') line_end++;
        size_t length = line_end - offset;
        if (length > 0 && order_data[offset + length - 1] == '\r') length--;
        if (length >= BI_BOOTSTRAP_STRING_LIMIT) {
            valid = false;
            break;
        }

        char line[BI_BOOTSTRAP_STRING_LIMIT];
        if (length > 0) memcpy(line, order_data + offset, length);
        line[length] = '\0';
        if (length > 0) {
            if (mod_count >= BI_BOOTSTRAP_MAX_MODS || !bi_valid_mod_id(line)) {
                valid = false;
                break;
            }
            bool duplicate_id = false;
            for (uint32_t index = 0; index < mod_count; index++) {
                if (strcmp(mod_ids[index], line) == 0) {
                    duplicate_id = true;
                    break;
                }
            }
            if (duplicate_id) {
                bi_record_failure(line, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INVALID_ARGUMENT);
                bi_host_log(&g_host_context, 0, "Duplicate MOD identifier in activation order");
                valid = false;
                break;
            }

            CFURLRef framework_url = NULL;
            if (!bi_find_framework_for_mod_id(frameworks_url, line, &framework_url)) {
                bi_record_failure(line, BI_MOD_FAILURE_STAGE_FRAMEWORK_RESOLUTION, BI_MOD_ERROR_DEPENDENCY);
                bi_host_log(&g_host_context, 0, "Enabled MOD has no matching embedded Framework");
                valid = false;
                break;
            }
            memcpy(mod_ids[mod_count], line, length + 1);
            framework_urls[mod_count] = framework_url;
            mod_count++;
        }
        offset = line_end < order_bytes ? line_end + 1 : order_bytes;
    }
    CFRelease(frameworks_url);

    if (valid && mod_count > 0) {
        if (!bi_write_startup_pending(mod_ids, mod_count)) {
            bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INITIALIZATION);
            bi_host_log(&g_host_context, 0, "Could not persist startup health marker; native MODs are skipped");
            bi_write_bootstrap_status("STARTUP_HEALTH_MARKER_WRITE_FAILED_MODS_SKIPPED");
            valid = false;
        } else {
            BIModResult result = BIModBootstrapLoadFrameworks(framework_urls, mod_count);
            /* A returned result means the process survived the startup load transaction. */
            if (!bi_remove_startup_state(BI_STARTUP_PENDING_FILE)) {
                bi_host_log(&g_host_context, 0, "Could not clear startup health marker; next launch will use safe mode");
                bi_write_bootstrap_status("STARTUP_HEALTH_MARKER_CLEAR_FAILED");
            }
            if (result != BI_MOD_OK) {
                bi_host_log(&g_host_context, 0, "Native MOD startup sequence failed and was rolled back");
                valid = false;
            }
        }
    } else if (valid) {
        bi_host_log(&g_host_context, 1, "Embedded MOD load order is empty");
    }

    for (uint32_t index = 0; index < mod_count; index++) {
        if (framework_urls[index] != NULL) CFRelease(framework_urls[index]);
    }
    if (!valid) {
        if (g_failure_count == 0) {
            bi_record_failure(NULL, BI_MOD_FAILURE_STAGE_CONFIGURATION, BI_MOD_ERROR_INVALID_ARGUMENT);
        }
        bi_host_log(&g_host_context, 0, "Native MOD startup configuration rejected");
    }
}

uint32_t BIModBootstrapRegisteredCount(void) {
    if (pthread_main_np() != 1) return 0;
    return g_record_count;
}

BIModResult BIModBootstrapGetModInfo(uint32_t index, BIModRuntimeModInfo *out_info) {
    if (pthread_main_np() != 1 || out_info == NULL ||
        out_info->struct_size < offsetof(BIModRuntimeModInfo, is_active) +
                                  sizeof(out_info->is_active) ||
        index >= g_record_count) {
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    const BIModLoadedRecord *record = &g_records[index];
    if (record->registration == NULL) return BI_MOD_ERROR_INITIALIZATION;
    const BIModDescriptor *descriptor = &record->registration->descriptor;
    out_info->mod_id = descriptor->mod_id;
    out_info->display_name = descriptor->display_name;
    out_info->version = descriptor->version;
    out_info->is_active = record->active ? 1u : 0u;
    return BI_MOD_OK;
}

uint32_t BIModBootstrapLoadedCount(void) {
    if (pthread_main_np() != 1) return 0;
    uint32_t active_count = 0;
    for (uint32_t index = 0; index < g_record_count; index++) {
        if (g_records[index].active) active_count++;
    }
    return active_count;
}

uint32_t BIModBootstrapFailureCount(void) {
    if (pthread_main_np() != 1) return 0;
    return g_failure_count;
}

BIModResult BIModBootstrapGetFailureInfo(uint32_t index, BIModRuntimeFailureInfo *out_info) {
    if (pthread_main_np() != 1 || out_info == NULL ||
        out_info->struct_size < offsetof(BIModRuntimeFailureInfo, result) +
                                  sizeof(out_info->result) ||
        index >= g_failure_count) {
        return BI_MOD_ERROR_INVALID_ARGUMENT;
    }
    out_info->mod_id = g_failures[index].mod_id;
    out_info->stage = g_failures[index].stage;
    out_info->result = g_failures[index].result;
    return BI_MOD_OK;
}

static void bi_write_bootstrap_status(const char *message) {
    if (message == NULL) return;
    const char *home = getenv("HOME");
    if (home == NULL || home[0] == '\0') return;
    char directory[PATH_MAX];
    char path[PATH_MAX];
    int n = snprintf(directory, sizeof(directory), "%s/Documents/BedrockIOSMods", home);
    if (n <= 0 || (size_t)n >= sizeof(directory)) return;
    if (mkdir(directory, 0700) != 0 && errno != EEXIST) return;

    struct stat directory_stat;
    if (lstat(directory, &directory_stat) != 0 ||
        !S_ISDIR(directory_stat.st_mode) || S_ISLNK(directory_stat.st_mode) ||
        (directory_stat.st_mode & 077) != 0) {
        return;
    }

    n = snprintf(path, sizeof(path), "%s/bootstrap-status.txt", directory);
    if (n <= 0 || (size_t)n >= sizeof(path)) return;

    /* Never follow a pre-existing status-file symlink outside this directory. */
    int descriptor = open(path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0600);
    if (descriptor < 0) return;

    struct stat file_stat;
    if (fstat(descriptor, &file_stat) != 0 || !S_ISREG(file_stat.st_mode)) {
        close(descriptor);
        return;
    }
    /* Keep repeated launch diagnostics bounded instead of growing forever. */
    if (file_stat.st_size > 64 * 1024 && ftruncate(descriptor, 0) != 0) {
        close(descriptor);
        return;
    }

    size_t length = strnlen(message, 1024);
    if (length == 1024) {
        close(descriptor);
        return;
    }
    char line[1026];
    memcpy(line, message, length);
    line[length] = '\n';
    size_t total = length + 1;
    size_t offset = 0;
    while (offset < total) {
        ssize_t written = write(descriptor, line + offset, total - offset);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) break;
        offset += (size_t)written;
    }
    (void)fchmod(descriptor, 0600);
    close(descriptor);
}

static CFBundleRef g_modmenu_bundle = NULL;
static bool g_modmenu_install_attempted = false;

static void bi_install_modmenu_overlay(void) {
    if (g_modmenu_install_attempted) return;
    g_modmenu_install_attempted = true;

    CFBundleRef main_bundle = CFBundleGetMainBundle();
    if (main_bundle == NULL) {
        bi_write_bootstrap_status("MODMENU_MAIN_BUNDLE_UNAVAILABLE");
        return;
    }
    /*
     * Use the same concrete App.app/Frameworks resolution as native MODs.
     * CFBundleCopyPrivateFrameworksURL can resolve a different location on
     * some bundle layouts and would make the built-in menu disagree with the
     * loader's framework search root.
     */
    CFURLRef frameworks_url = bi_copy_frameworks_url(main_bundle);
    if (frameworks_url == NULL) {
        bi_write_bootstrap_status("MODMENU_FRAMEWORKS_DIRECTORY_UNAVAILABLE");
        return;
    }
    CFURLRef menu_url = CFURLCreateCopyAppendingPathComponent(
        kCFAllocatorDefault, frameworks_url, CFSTR("BedrockModMenu.framework"), true
    );
    CFRelease(frameworks_url);
    if (menu_url == NULL) {
        bi_write_bootstrap_status("MODMENU_FRAMEWORK_URL_UNAVAILABLE");
        return;
    }

    CFBundleRef menu_bundle = CFBundleCreate(kCFAllocatorDefault, menu_url);
    CFRelease(menu_url);
    if (menu_bundle == NULL) {
        bi_write_bootstrap_status("MODMENU_BUNDLE_CREATE_FAILED");
        return;
    }

    CFErrorRef load_error = NULL;
    if (!CFBundleLoadExecutableAndReturnError(menu_bundle, &load_error)) {
        bi_write_bootstrap_status("MODMENU_EXECUTABLE_LOAD_FAILED");
        if (load_error != NULL) CFRelease(load_error);
        CFRelease(menu_bundle);
        return;
    }
    if (load_error != NULL) CFRelease(load_error);

    typedef void (*BIModMenuInstallOverlayFunction)(void);
    BIModMenuInstallOverlayFunction install_overlay =
        (BIModMenuInstallOverlayFunction)CFBundleGetFunctionPointerForName(
            menu_bundle, CFSTR("BIModMenuInstallOverlay")
        );
    if (install_overlay == NULL) {
        bi_write_bootstrap_status("MODMENU_INSTALL_SYMBOL_MISSING");
        CFRelease(menu_bundle);
        return;
    }

    /* Keep the CFBundle alive for the lifetime of the process. */
    g_modmenu_bundle = menu_bundle;
    bi_write_bootstrap_status("MODMENU_FRAMEWORK_LOADED");
    install_overlay();
    bi_write_bootstrap_status("MODMENU_OVERLAY_INSTALL_REQUESTED");
}

static void bi_load_startup_mods_on_main_queue(void *context) {
    (void)context;
    bi_write_bootstrap_status("MAIN_QUEUE_REACHED");
    bi_load_startup_mods();
    bi_install_modmenu_overlay();
    char count_status[96];
    int written = snprintf(count_status, sizeof(count_status),
                           "REGISTERED_MOD_COUNT=%u",
                           (unsigned)BIModBootstrapRegisteredCount());
    if (written > 0 && (size_t)written < sizeof(count_status)) {
        bi_write_bootstrap_status(count_status);
    }
    written = snprintf(count_status, sizeof(count_status),
                       "ACTIVE_MOD_COUNT=%u",
                       (unsigned)BIModBootstrapLoadedCount());
    if (written > 0 && (size_t)written < sizeof(count_status)) {
        bi_write_bootstrap_status(count_status);
    }
    bi_write_bootstrap_status("STARTUP_MOD_SCAN_FINISHED");
}

__attribute__((constructor))
static void bi_bootstrap_constructor(void) {
    os_log(OS_LOG_DEFAULT, "Bedrock native MOD Bootstrap constructor reached");
    bi_write_bootstrap_status("CONSTRUCTOR_REACHED");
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
uint32_t BIModBootstrapRegisteredCount(void) { return 0; }
BIModResult BIModBootstrapGetModInfo(uint32_t index, BIModRuntimeModInfo *out_info) { (void)index; (void)out_info; return BI_MOD_ERROR_INITIALIZATION; }
uint32_t BIModBootstrapFailureCount(void) { return 0; }
BIModResult BIModBootstrapGetFailureInfo(uint32_t index, BIModRuntimeFailureInfo *out_info) { (void)index; (void)out_info; return BI_MOD_ERROR_INITIALIZATION; }

#endif
