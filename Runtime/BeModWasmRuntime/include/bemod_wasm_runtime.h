#ifndef BEMOD_WASM_RUNTIME_H
#define BEMOD_WASM_RUNTIME_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum BeModHostAPIMask {
    BEMOD_HOST_API_LOGGING = 1,
    BEMOD_HOST_API_GAME_SNAPSHOT = 2,
    // Event callbacks are host-invoked exports; this bit is negotiated at create time.
    BEMOD_HOST_API_GAME_EVENTS = 4
};

enum BeModRuntimeStatus {
    BEMOD_RUNTIME_OK = 0,
    BEMOD_RUNTIME_INVALID_ARGUMENT = 1,
    BEMOD_RUNTIME_INVALID_MODULE = 2,
    BEMOD_RUNTIME_IMPORT_REJECTED = 3,
    BEMOD_RUNTIME_RESOURCE_LIMIT = 4,
    BEMOD_RUNTIME_INVALID_HANDLE = 5,
    BEMOD_RUNTIME_CANCELLED = 6,
    BEMOD_RUNTIME_EXPORT_OR_TRAP = 7,
    BEMOD_RUNTIME_BUSY = 8,
    BEMOD_RUNTIME_NO_LOG = 9,
    BEMOD_RUNTIME_BUFFER_TOO_SMALL = 10,
    BEMOD_RUNTIME_EXPORT_NOT_FOUND = 11,
    BEMOD_RUNTIME_INTERNAL = 255
};

uint32_t bemod_runtime_abi_version(void);
int32_t bemod_instance_create(const uint8_t *wasm_ptr, size_t wasm_len,
                              uint64_t fuel_per_call, uint64_t host_api_mask,
                              size_t memory_limit_bytes, uint64_t *out_handle);
int32_t bemod_instance_call(uint64_t handle, const uint8_t *export_name_ptr,
                            size_t export_name_len, uint32_t *out_trap_code);
int32_t bemod_instance_set_game_snapshot(uint64_t handle, const uint8_t *snapshot_ptr,
                                         size_t snapshot_len);
int32_t bemod_instance_read_log(uint64_t handle, uint8_t *out_ptr, size_t out_capacity, size_t *out_length);
int32_t bemod_instance_cancel_between_calls(uint64_t handle);
int32_t bemod_instance_destroy(uint64_t handle);

#ifdef __cplusplus
}
#endif
#endif
