/*
 * BIModAPI.h — Bedrock iOS Native Mod ABI (DRAFT ONLY)
 *
 * This is an interface sketch, not a working loader or a supported Minecraft API.
 * No iOS runtime loading path has been verified. Do not compile/distribute mods
 * against this draft until the host loader, signing model, and ABI are proven.
 */

#ifndef BI_MOD_API_H
#define BI_MOD_API_H

#include <stddef.h>
#include <stdint.h>

#if defined(__cplusplus)
extern "C" {
#endif

#define BI_MOD_ABI_MAJOR 1u
#define BI_MOD_ABI_MINOR 0u

typedef struct BIModHostContext BIModHostContext;
typedef struct BIModInstance BIModInstance;

typedef enum BIModResult {
    BI_MOD_OK = 0,
    BI_MOD_ERROR_INVALID_ARGUMENT = 1,
    BI_MOD_ERROR_UNSUPPORTED_ABI = 2,
    BI_MOD_ERROR_INCOMPATIBLE_GAME = 3,
    BI_MOD_ERROR_DEPENDENCY = 4,
    BI_MOD_ERROR_INITIALIZATION = 5,
    BI_MOD_ERROR_PERMISSION = 6
} BIModResult;

typedef struct BIModHostAPI {
    uint32_t struct_size;
    uint32_t abi_major;
    uint32_t abi_minor;
    void *user_data;

    void (*log)(void *user_data, int level, const char *message);
    const char *(*get_game_version)(void *user_data);
    /* Returns a host-owned per-MOD directory path; NULL means unavailable. Do not free it. */
    const char *(*get_mod_data_directory)(const BIModInstance *instance, void *user_data);
} BIModHostAPI;

typedef struct BIModDescriptor {
    uint32_t struct_size;
    uint32_t abi_major;
    uint32_t abi_minor;
    const char *mod_id;
    const char *version;
    const char *display_name;
} BIModDescriptor;

/*\n * Lifecycle safety contract for ABI 1.x:\n * - load must not publish callbacks, hooks, observers, or background work.\n * - disable must prevent new work, unregister host/game callbacks, stop workers,\n *   and synchronously wait until no callback can still enter MOD code.\n * - unload is called only after disable returns and may release MOD state.\n * The host cannot prove a MOD obeys this contract; untrusted MODs are not safe.\n */\ntypedef struct BIModCallbacks {
    uint32_t struct_size;
    BIModResult (*load)(BIModInstance *instance,
                        const BIModHostAPI *host,
                        void **mod_state);
    BIModResult (*enable)(BIModInstance *instance, void *mod_state);
    void (*disable)(BIModInstance *instance, void *mod_state);
    void (*unload)(BIModInstance *instance, void *mod_state);
} BIModCallbacks;

typedef struct BIModRegistration {
    uint32_t struct_size;
    BIModDescriptor descriptor;
    BIModCallbacks callbacks;
} BIModRegistration;

/*
 * A future host loader could resolve this exact C symbol from a signed,
 * host-bundled Framework. The symbol is NOT currently called by Minecraft.
 */
const BIModRegistration *BIModGetRegistration(void);

#if defined(__cplusplus)
} /* extern "C" */
#endif

#endif /* BI_MOD_API_H */
