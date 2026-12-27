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

/* Calls MOD disable/unload callbacks in reverse load order. Framework executable mappings remain retained by CFBundle; no image-unmap guarantee is made. MODs must satisfy the lifecycle quiescence contract in BIModAPI.h. */
void BIModBootstrapDisableAll(void);

uint32_t BIModBootstrapLoadedCount(void);

/* Returns the most recent loader diagnostic. The returned string is host-owned. */
const char *BIModBootstrapLastErrorMessage(void);

#ifdef __cplusplus
}
#endif

#endif
