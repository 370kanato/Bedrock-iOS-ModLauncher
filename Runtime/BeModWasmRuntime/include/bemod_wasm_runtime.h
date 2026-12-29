#ifndef BEMOD_WASM_RUNTIME_H
#define BEMOD_WASM_RUNTIME_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint32_t bemod_runtime_abi_version(void);
int32_t bemod_instance_create(const uint8_t *wasm_ptr, size_t wasm_len,
                              uint64_t fuel_per_call, size_t memory_limit_bytes,
                              uint64_t *out_handle);
int32_t bemod_instance_call(uint64_t handle, const uint8_t *export_name_ptr,
                            size_t export_name_len, uint32_t *out_trap_code);
int32_t bemod_instance_cancel_between_calls(uint64_t handle);
int32_t bemod_instance_destroy(uint64_t handle);

#ifdef __cplusplus
}
#endif
#endif
