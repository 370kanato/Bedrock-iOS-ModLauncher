#ifndef BI_BOOTSTRAP_H
#define BI_BOOTSTRAP_H

#include "BIModAPI.h"
#include <stdint.h>

#if defined(__APPLE__)
#include <CoreFoundation/CoreFoundation.h>
typedef CFURLRef BIModFrameworkURL;
#else
typedef const void *BIModFrameworkURL;
#endif

#ifdef __cplusplus
extern "C" {
#endif

/*
 * All registry operations must be called on the process main thread. Calls from
 * other threads are rejected (or ignored for void/count accessors). Registry
 * mutations re-entered from MOD callbacks are also rejected to protect the
 * in-progress activation/rollback transaction.
 * Loads one signed MOD Framework already embedded directly in the host app's
 * private Frameworks directory. The caller is responsible for dependency order.
 */
BIModResult BIModBootstrapLoadFramework(BIModFrameworkURL frameworkURL);

/* Loads a dependency-first sequence. If any load fails, MODs activated by this call are rolled back. */
BIModResult BIModBootstrapLoadFrameworks(const BIModFrameworkURL *frameworkURLs, uint32_t count);

/* Disables and unloads MOD callbacks in reverse load order. Framework mappings are retained for re-enable. */
void BIModBootstrapDisableAll(void);

uint32_t BIModBootstrapLoadedCount(void);

/*
 * Read-only registry snapshot for the IPA-embedded ModMenu.
 * Must be called on the process main thread. Returns the number of registered
 * MODs (including disabled records), or BI_MOD_ERROR_INVALID_ARGUMENT when
 * out_info is NULL / index is out of range / called off-main-thread.
 *
 * String pointers are borrowed from the loaded Framework and remain valid
 * while that Framework remains registered. The caller must copy strings it
 * needs to retain. struct_size must cover the required prefix through is_active; larger future structs are accepted.
 */
typedef struct BIModRuntimeModInfo {
    uint32_t struct_size;
    const char *mod_id;
    const char *display_name;
    const char *version;
    uint32_t is_active;
} BIModRuntimeModInfo;

enum {
    BI_MOD_FAILURE_STAGE_CONFIGURATION = 1,
    BI_MOD_FAILURE_STAGE_FRAMEWORK_RESOLUTION = 2,
    BI_MOD_FAILURE_STAGE_LOAD = 3,
    BI_MOD_FAILURE_STAGE_EXECUTABLE_LOAD = 4,
    BI_MOD_FAILURE_STAGE_REGISTRATION = 5
};

/*
 * Failure snapshot strings are borrowed from Bootstrap-owned static storage.
 * They remain valid until the next startup scan resets the failure snapshot.
 * Accessors must be called on the process main thread; copy mod_id if retained.
 * struct_size must cover the required prefix through result; larger future structs are accepted.
 */
typedef struct BIModRuntimeFailureInfo {
    uint32_t struct_size;
    const char *mod_id;
    uint32_t stage;
    int32_t result;
} BIModRuntimeFailureInfo;

uint32_t BIModBootstrapRegisteredCount(void);
BIModResult BIModBootstrapGetModInfo(uint32_t index, BIModRuntimeModInfo *out_info);
uint32_t BIModBootstrapFailureCount(void);
BIModResult BIModBootstrapGetFailureInfo(uint32_t index, BIModRuntimeFailureInfo *out_info);

#ifdef __cplusplus
}
#endif

#endif
