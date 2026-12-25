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
 * Loads one signed MOD Framework already embedded directly in the host app's
 * private Frameworks directory. The caller is responsible for dependency order.
 */
BIModResult BIModBootstrapLoadFramework(BIModFrameworkURL frameworkURL);

/* Disables and unloads MOD callbacks in reverse load order. Code remains mapped. */
void BIModBootstrapDisableAll(void);

uint32_t BIModBootstrapLoadedCount(void);

#ifdef __cplusplus
}
#endif

#endif
