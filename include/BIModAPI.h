/*
 * Compatibility copy of Sources/BedrockBootstrap/include/BIModAPI.h.
 *
 * Keep this public include path byte-for-byte synchronized with the canonical
 * Bootstrap header. The ABI is implemented by the host loader but remains a
 * draft and is not a stable third-party SDK or Minecraft gameplay API.
 */
/*
 * BIModAPI.h — BeMod Native MOD ABI (DRAFT)
 *
 * A host-side CFBundle loader and lifecycle callback path are implemented in
 * BedrockBootstrap. The HelloMod registration/load/enable/disable/unload path
 * has NOT yet been verified inside Minecraft on a device.
 *
 * This header is therefore a draft ABI, not a stable developer SDK and not a
 * supported Minecraft game API. No player/entity/world/render hooks or other
 * stable Minecraft-internal API have been established. Do not treat game
 * capabilities as available until they are implemented and verified per build.
 */
#ifndef BI_MOD_API_H
#define BI_MOD_API_H

#include <stddef.h>
#include <stdint.h>

#if defined(__cplusplus)
extern "C" {
#endif

#define BI_MOD_ABI_MAJOR 1u
#define BI_MOD_ABI_MINOR 1u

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

/*
 * struct_size is the byte length of the host-provided prefix. MODs must
 * validate only through the last field they require, then gate every optional
 * trailing field with an offsetof + sizeof(member) check. This permits newer
 * hosts to append fields without forcing older compatible hosts to grow.
 */
typedef struct BIModHostAPI {
    uint32_t struct_size;
    uint32_t abi_major;
    uint32_t abi_minor;
    void *user_data;

    void (*log)(void *user_data, int level, const char *message);
    /* Reserved for a verified Minecraft game version; currently NULL. */
    const char *(*get_game_version)(void *user_data);
    /* Returns a host-owned per-MOD directory path; NULL means unavailable. Do not free it. */
    const char *(*get_mod_data_directory)(const BIModInstance *instance, void *user_data);
    /* Host app bundle version metadata; not a Minecraft version/fingerprint. */
    const char *(*get_host_app_version)(void *user_data);
} BIModHostAPI;

typedef struct BIModDescriptor {
    uint32_t struct_size;
    uint32_t abi_major;
    uint32_t abi_minor;
    const char *mod_id;
    const char *version;
    const char *display_name;
} BIModDescriptor;

typedef struct BIModCallbacks {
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
 * The current BedrockBootstrap host loader resolves this exact C symbol from
 * a signed, host-bundled Framework. This is a BeMod host entrypoint; it is not
 * a Minecraft-provided extension point or a stable Minecraft game API.
 */
const BIModRegistration *BIModGetRegistration(void);

#if defined(__cplusplus)
} /* extern "C" */
#endif

#endif /* BI_MOD_API_H */
