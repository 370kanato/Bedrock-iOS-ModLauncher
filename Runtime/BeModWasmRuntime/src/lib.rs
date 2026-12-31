//! Minimal, no-WASI Wasmi runtime boundary for BeMod.
//!
//! ABI v3 admits only explicitly negotiated logging and bounded read-only game
//! snapshot imports. There is no WASI or ambient filesystem/network access.
//! It is an interpreter (no JIT/executable-memory requirement).

use std::collections::{HashMap, VecDeque};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;
use std::ptr;
use std::str;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

use wasmi::{Caller, CompilationMode, Config, Engine, EnforcedLimits, Extern, Instance, Linker, Module, Store, StoreLimits, StoreLimitsBuilder};

const ABI_VERSION: u32 = 3;
const HOST_API_LOGGING: u64 = 1;
const HOST_API_GAME_SNAPSHOT: u64 = 2;
// Event callbacks are host-invoked exports, not guest imports. The bit is
// negotiated so the host can dispatch only to MODs that declared this API.
const HOST_API_GAME_EVENTS: u64 = 4;
const HOST_API_KNOWN_MASK: u64 = HOST_API_LOGGING | HOST_API_GAME_SNAPSHOT | HOST_API_GAME_EVENTS;
const STATUS_OK: i32 = 0;
const STATUS_INVALID_ARGUMENT: i32 = 1;
const STATUS_INVALID_MODULE: i32 = 2;
const STATUS_IMPORT_REJECTED: i32 = 3;
const STATUS_RESOURCE_LIMIT: i32 = 4;
const STATUS_INVALID_HANDLE: i32 = 5;
const STATUS_CANCELLED: i32 = 6;
const STATUS_EXPORT_OR_TRAP: i32 = 7;
const STATUS_BUSY: i32 = 8;
const STATUS_NO_LOG: i32 = 9;
const STATUS_BUFFER_TOO_SMALL: i32 = 10;
const STATUS_EXPORT_NOT_FOUND: i32 = 11;
const STATUS_INTERNAL: i32 = 255;

const MAX_HOST_CALLS_PER_INSTANCE: u32 = 128;
const MAX_HOST_BYTES_PER_INSTANCE: usize = 64 * 1024;
const MAX_LOG_ENTRY_BYTES: usize = 4 * 1024;
const MAX_GAME_SNAPSHOT_BYTES: usize = 64 * 1024;
const MAX_GAME_SNAPSHOT_READS_PER_INVOCATION: u32 = 16;
const MAX_GAME_SNAPSHOT_BYTES_PER_INVOCATION: usize = 64 * 1024;
const MAX_LOG_QUEUE_BYTES: usize = 16 * 1024;
const MAX_LOG_QUEUE_ENTRIES: usize = 32;

const MAX_MODULE_BYTES: usize = 16 * 1024 * 1024;
const MAX_MEMORY_BYTES: usize = 256 * 1024 * 1024;
#[cfg(test)]
const DEFAULT_FUEL: u64 = 10_000_000;
const MAX_FUEL: u64 = 100_000_000;
const MAX_STACK_BYTES: usize = 1024 * 1024;
const MAX_EXPORT_NAME_BYTES: usize = 96;
const MAX_INSTANCES: usize = 16;
const MAX_CONCURRENT_CALLS: usize = 4;
const MAX_CONCURRENT_COMPILATIONS: usize = 2;
const MAX_AGGREGATE_MEMORY_BYTES: usize = 512 * 1024 * 1024;
const MAX_AGGREGATE_MODULE_BYTES: usize = 64 * 1024 * 1024;

struct HostState {
    limits: StoreLimits,
    host_calls: u32,
    host_bytes: usize,
    log_bytes: usize,
    logs: VecDeque<Vec<u8>>,
    game_snapshot: Vec<u8>,
    snapshot_reads_this_call: u32,
    snapshot_bytes_this_call: usize,
}

struct RuntimeInstance {
    _engine: Engine,
    store: Store<HostState>,
    instance: Instance,
    fuel_per_call: u64,
    host_api_mask: u64,
    cancelled: AtomicBool,
    reserved_memory_bytes: usize,
    reserved_module_bytes: usize,
}

impl Drop for RuntimeInstance {
    fn drop(&mut self) {
        RESERVED_MEMORY_BYTES.fetch_sub(self.reserved_memory_bytes, Ordering::AcqRel);
        RESERVED_MODULE_BYTES.fetch_sub(self.reserved_module_bytes, Ordering::AcqRel);
    }
}

struct ResourceReservation {
    memory_bytes: usize,
    module_bytes: usize,
    committed: bool,
}

impl ResourceReservation {
    fn acquire(memory_bytes: usize, module_bytes: usize) -> Option<Self> {
        if !reserve(&RESERVED_MEMORY_BYTES, memory_bytes, MAX_AGGREGATE_MEMORY_BYTES) {
            return None;
        }
        if !reserve(&RESERVED_MODULE_BYTES, module_bytes, MAX_AGGREGATE_MODULE_BYTES) {
            RESERVED_MEMORY_BYTES.fetch_sub(memory_bytes, Ordering::AcqRel);
            return None;
        }
        Some(Self { memory_bytes, module_bytes, committed: false })
    }

    fn commit(mut self) -> (usize, usize) {
        self.committed = true;
        (self.memory_bytes, self.module_bytes)
    }
}

impl Drop for ResourceReservation {
    fn drop(&mut self) {
        if !self.committed {
            RESERVED_MEMORY_BYTES.fetch_sub(self.memory_bytes, Ordering::AcqRel);
            RESERVED_MODULE_BYTES.fetch_sub(self.module_bytes, Ordering::AcqRel);
        }
    }
}

struct CallPermit;
struct CompilationPermit;

impl CallPermit {
    fn acquire() -> Option<Self> {
        if reserve(&ACTIVE_CALLS, 1, MAX_CONCURRENT_CALLS) { Some(Self) } else { None }
    }
}

impl CompilationPermit {
    fn acquire() -> Option<Self> {
        if reserve(&ACTIVE_COMPILATIONS, 1, MAX_CONCURRENT_COMPILATIONS) { Some(Self) } else { None }
    }
}

impl Drop for CompilationPermit {
    fn drop(&mut self) {
        ACTIVE_COMPILATIONS.fetch_sub(1, Ordering::AcqRel);
    }
}

impl Drop for CallPermit {
    fn drop(&mut self) {
        ACTIVE_CALLS.fetch_sub(1, Ordering::AcqRel);
    }
}

fn reserve(counter: &AtomicUsize, amount: usize, maximum: usize) -> bool {
    let mut current = counter.load(Ordering::Acquire);
    loop {
        let Some(next) = current.checked_add(amount) else { return false; };
        if next > maximum { return false; }
        match counter.compare_exchange_weak(current, next, Ordering::AcqRel, Ordering::Acquire) {
            Ok(_) => return true,
            Err(observed) => current = observed,
        }
    }
}

static NEXT_HANDLE: AtomicU64 = AtomicU64::new(1);
static RESERVED_MEMORY_BYTES: AtomicUsize = AtomicUsize::new(0);
static RESERVED_MODULE_BYTES: AtomicUsize = AtomicUsize::new(0);
static ACTIVE_CALLS: AtomicUsize = AtomicUsize::new(0);
static ACTIVE_COMPILATIONS: AtomicUsize = AtomicUsize::new(0);
static INSTANCES: OnceLock<Mutex<HashMap<u64, Arc<Mutex<RuntimeInstance>>>>> = OnceLock::new();

fn instances() -> &'static Mutex<HashMap<u64, Arc<Mutex<RuntimeInstance>>>> {
    INSTANCES.get_or_init(|| Mutex::new(HashMap::new()))
}

fn lock_unpoisoned<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn make_engine() -> Engine {
    let mut config = Config::default();
    config
        .consume_fuel(true)
        .compilation_mode(CompilationMode::Eager)
        .enforced_limits(EnforcedLimits::strict())
        .allow_start_fn(false)
        .wasm_multi_memory(false)
        .wasm_reference_types(false)
        .wasm_tail_call(false)
        .wasm_bulk_memory(false)
        .set_max_recursion_depth(256)
        .set_min_stack_height(64 * 1024)
        .set_max_stack_height(MAX_STACK_BYTES)
        .set_max_cached_stacks(0);
    Engine::new(&config)
}

fn allocate_handle() -> Option<u64> {
    let mut current = NEXT_HANDLE.load(Ordering::Relaxed);
    loop {
        if current == 0 || current == u64::MAX {
            return None;
        }
        match NEXT_HANDLE.compare_exchange_weak(
            current, current + 1, Ordering::Relaxed, Ordering::Relaxed
        ) {
            Ok(_) => return Some(current),
            Err(observed) => current = observed,
        }
    }
}

fn create_inner(
    wasm_ptr: *const u8,
    wasm_len: usize,
    fuel_per_call: u64,
    host_api_mask: u64,
    memory_limit: usize,
    out_handle: *mut u64,
) -> i32 {
    if out_handle.is_null() {
        return STATUS_INVALID_ARGUMENT;
    }
    // Always clear a valid output slot, including when the module pointer or
    // length is invalid. Callers must never observe a stale handle on failure.
    unsafe { *out_handle = 0; }
    if wasm_ptr.is_null() || wasm_len == 0 {
        return STATUS_INVALID_ARGUMENT;
    }
    if wasm_len > MAX_MODULE_BYTES || fuel_per_call == 0 || fuel_per_call > MAX_FUEL ||
        host_api_mask & !HOST_API_KNOWN_MASK != 0 ||
        memory_limit == 0 || memory_limit > MAX_MEMORY_BYTES {
        return STATUS_INVALID_ARGUMENT;
    }

    let reservation = match ResourceReservation::acquire(memory_limit, wasm_len) {
        Some(reservation) => reservation,
        None => return STATUS_RESOURCE_LIMIT,
    };
    let _compilation_permit = match CompilationPermit::acquire() {
        Some(permit) => permit,
        None => return STATUS_BUSY,
    };
    // Copy caller-owned bytes before parsing; no borrowed FFI buffer escapes this call.
    let wasm = unsafe { slice::from_raw_parts(wasm_ptr, wasm_len) }.to_vec();
    let engine = make_engine();
    let module = match Module::new(&engine, &wasm) {
        Ok(module) => module,
        Err(_) => return STATUS_INVALID_MODULE,
    };

    // ABI v3 exposes only the explicitly masked logging and read-only game snapshot imports. The linker below
    // supplies its signature; unknown namespaces/names or an unnegotiated API
    // are rejected here before instantiation.
    for item in module.imports() {
        if item.module() != "bemod" {
            return STATUS_IMPORT_REJECTED;
        }
        match item.name() {
            "log" if host_api_mask & HOST_API_LOGGING != 0 => {}
            "game_snapshot" if host_api_mask & HOST_API_GAME_SNAPSHOT != 0 => {}
            _ => return STATUS_IMPORT_REJECTED,
        }
    }
    let limits = StoreLimitsBuilder::new()
        .memory_size(memory_limit)
        .instances(1)
        .memories(1)
        .tables(1)
        .table_elements(1024)
        .trap_on_grow_failure(true)
        .build();
    let mut store = Store::new(&engine, HostState {
        limits,
        host_calls: 0,
        host_bytes: 0,
        log_bytes: 0,
        logs: VecDeque::new(),
        game_snapshot: Vec::new(),
        snapshot_reads_this_call: 0,
        snapshot_bytes_this_call: 0,
    });
    store.limiter(|state| &mut state.limits);
    let mut linker = Linker::<HostState>::new(&engine);
    if linker.func_wrap("bemod", "log", |mut caller: Caller<'_, HostState>, ptr: i32, len: i32| -> i32 {
        if ptr < 0 || len < 0 || len as usize > MAX_LOG_ENTRY_BYTES {
            return -1;
        }
        let length = len as usize;
        let (calls, bytes) = {
            let state = caller.data();
            (state.host_calls, state.host_bytes)
        };
        if calls >= MAX_HOST_CALLS_PER_INSTANCE ||
           bytes.checked_add(length).map_or(true, |next| next > MAX_HOST_BYTES_PER_INSTANCE) {
            return -3;
        }
        let memory = match caller.get_export("memory").and_then(Extern::into_memory) {
            Some(memory) => memory,
            None => return -2,
        };
        let mut payload = vec![0u8; length];
        if memory.read(&caller, ptr as usize, &mut payload).is_err() {
            return -2;
        }
        let state = caller.data_mut();
        state.host_calls += 1;
        state.host_bytes += length;
        while state.log_bytes + length > MAX_LOG_QUEUE_BYTES || state.logs.len() >= MAX_LOG_QUEUE_ENTRIES {
            if let Some(oldest) = state.logs.pop_front() {
                state.log_bytes = state.log_bytes.saturating_sub(oldest.len());
            } else {
                break;
            }
        }
        if length <= MAX_LOG_QUEUE_BYTES {
            state.log_bytes += length;
            state.logs.push_back(payload);
        }
        0
    }).is_err() {
        return STATUS_INTERNAL;
    }
    if linker.func_wrap("bemod", "game_snapshot", |mut caller: Caller<'_, HostState>, ptr: i32, capacity: i32| -> i32 {
        if ptr < 0 || capacity < 0 {
            return -1;
        }
        let snapshot = caller.data().game_snapshot.clone();
        if snapshot.is_empty() {
            return 0;
        }
        if snapshot.len() > capacity as usize {
            return -4;
        }
        let (reads, bytes) = {
            let state = caller.data();
            (state.snapshot_reads_this_call, state.snapshot_bytes_this_call)
        };
        if reads >= MAX_GAME_SNAPSHOT_READS_PER_INVOCATION ||
           bytes.checked_add(snapshot.len()).map_or(true, |next| next > MAX_GAME_SNAPSHOT_BYTES_PER_INVOCATION) {
            return -3;
        }
        let memory = match caller.get_export("memory").and_then(Extern::into_memory) {
            Some(memory) => memory,
            None => return -2,
        };
        if memory.write(&mut caller, ptr as usize, &snapshot).is_err() {
            return -2;
        }
        let state = caller.data_mut();
        state.snapshot_reads_this_call += 1;
        state.snapshot_bytes_this_call += snapshot.len();
        snapshot.len() as i32
    }).is_err() {
        return STATUS_INTERNAL;
    }
    let instance = match linker.instantiate_and_start(&mut store, &module) {
        Ok(instance) => instance,
        Err(_) => return STATUS_INVALID_MODULE,
    };

    let handle = match allocate_handle() {
        Some(handle) => handle,
        None => return STATUS_INTERNAL,
    };
    let (reserved_memory_bytes, reserved_module_bytes) = reservation.commit();
    let runtime = RuntimeInstance {
        _engine: engine,
        store,
        instance,
        fuel_per_call,
        host_api_mask,
        cancelled: AtomicBool::new(false),
        reserved_memory_bytes,
        reserved_module_bytes,
    };
    let mut map = lock_unpoisoned(instances());
    if map.len() >= MAX_INSTANCES {
        return STATUS_RESOURCE_LIMIT;
    }
    map.insert(handle, Arc::new(Mutex::new(runtime)));
    unsafe { *out_handle = handle; }
    STATUS_OK
}

#[no_mangle]
pub extern "C" fn bemod_runtime_abi_version() -> u32 {
    ABI_VERSION
}

/// Creates an isolated instance from a copied Wasm binary.
/// Per-memory, aggregate reserved-memory, and aggregate compiled-module byte limits are enforced here.
#[no_mangle]
pub extern "C" fn bemod_instance_create(
    wasm_ptr: *const u8,
    wasm_len: usize,
    fuel_per_call: u64,
    host_api_mask: u64,
    memory_limit_bytes: usize,
    out_handle: *mut u64,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        create_inner(wasm_ptr, wasm_len, fuel_per_call, host_api_mask, memory_limit_bytes, out_handle)
    })).unwrap_or(STATUS_INTERNAL)
}

/// Calls a no-argument/no-result exported lifecycle function. Guest code can import only the declared, bounded ABI v3 host APIs; all other imports are rejected.
#[no_mangle]
pub extern "C" fn bemod_instance_call(
    handle: u64,
    export_name_ptr: *const u8,
    export_name_len: usize,
    out_trap_code: *mut u32,
) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if handle == 0 || export_name_ptr.is_null() || export_name_len == 0 ||
            export_name_len > MAX_EXPORT_NAME_BYTES || out_trap_code.is_null() {
            return STATUS_INVALID_ARGUMENT;
        }
        unsafe { *out_trap_code = 0; }
        let name_bytes = unsafe { slice::from_raw_parts(export_name_ptr, export_name_len) };
        let name = match str::from_utf8(name_bytes) {
            Ok(name) if name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_') => name,
            _ => return STATUS_INVALID_ARGUMENT,
        };
        let runtime = {
            let map = lock_unpoisoned(instances());
            match map.get(&handle) {
                Some(runtime) => Arc::clone(runtime),
                None => return STATUS_INVALID_HANDLE,
            }
        };
        let mut runtime = lock_unpoisoned(&runtime);
        if runtime.cancelled.load(Ordering::Acquire) {
            return STATUS_CANCELLED;
        }
        let _call_permit = match CallPermit::acquire() {
            Some(permit) => permit,
            None => return STATUS_BUSY,
        };
        let fuel_per_call = runtime.fuel_per_call;
        if runtime.store.set_fuel(fuel_per_call).is_err() {
            return STATUS_INTERNAL;
        }
        let function = match runtime.instance.get_typed_func::<(), ()>(&runtime.store, name) {
            Ok(function) => function,
            Err(_) => return STATUS_EXPORT_NOT_FOUND,
        };
        {
            let state = runtime.store.data_mut();
            state.snapshot_reads_this_call = 0;
            state.snapshot_bytes_this_call = 0;
        }
        match function.call(&mut runtime.store, ()) {
            Ok(()) => STATUS_OK,
            Err(_) => {
                unsafe { *out_trap_code = 1; }
                STATUS_EXPORT_OR_TRAP
            },
        }
    }));
    match result {
        Ok(status) => status,
        Err(_) => {
            let runtime = {
                let map = lock_unpoisoned(instances());
                map.get(&handle).map(Arc::clone)
            };
            if let Some(runtime) = runtime {
                lock_unpoisoned(&runtime).cancelled.store(true, Ordering::Release);
            }
            STATUS_INTERNAL
        }
    }
}

/// Replaces the bounded, per-instance read-only game snapshot visible to the
/// guest through the permission-gated `bemod.game_snapshot(ptr, capacity)` import.
#[no_mangle]
pub extern "C" fn bemod_instance_set_game_snapshot(
    handle: u64,
    snapshot_ptr: *const u8,
    snapshot_len: usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if handle == 0 || snapshot_len > MAX_GAME_SNAPSHOT_BYTES ||
            (snapshot_len > 0 && snapshot_ptr.is_null()) {
            return STATUS_INVALID_ARGUMENT;
        }
        let runtime = {
            let map = lock_unpoisoned(instances());
            match map.get(&handle) {
                Some(runtime) => Arc::clone(runtime),
                None => return STATUS_INVALID_HANDLE,
            }
        };
        let mut runtime = lock_unpoisoned(&runtime);
        if runtime.cancelled.load(Ordering::Acquire) {
            return STATUS_CANCELLED;
        }
        if runtime.host_api_mask & HOST_API_GAME_SNAPSHOT == 0 {
            return STATUS_IMPORT_REJECTED;
        }
        let snapshot = if snapshot_len == 0 {
            Vec::new()
        } else {
            unsafe { slice::from_raw_parts(snapshot_ptr, snapshot_len) }.to_vec()
        };
        runtime.store.data_mut().game_snapshot = snapshot;
        STATUS_OK
    })).unwrap_or(STATUS_INTERNAL)
}

/// Reads one bounded log record produced by the `bemod.log` import.
/// Returns STATUS_NO_LOG when the queue is empty and preserves a record when the buffer is too small.
#[no_mangle]
pub extern "C" fn bemod_instance_read_log(
    handle: u64,
    out_ptr: *mut u8,
    out_capacity: usize,
    out_length: *mut usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if handle == 0 || out_length.is_null() || (out_capacity > 0 && out_ptr.is_null()) {
            return STATUS_INVALID_ARGUMENT;
        }
        unsafe { *out_length = 0; }
        let runtime = {
            let map = lock_unpoisoned(instances());
            match map.get(&handle) {
                Some(runtime) => Arc::clone(runtime),
                None => return STATUS_INVALID_HANDLE,
            }
        };
        let mut runtime = lock_unpoisoned(&runtime);
        let Some(record) = runtime.store.data().logs.front() else { return STATUS_NO_LOG; };
        if record.len() > out_capacity {
            unsafe { *out_length = record.len(); }
            return STATUS_BUFFER_TOO_SMALL;
        }
        let record = runtime.store.data_mut().logs.pop_front().expect("front checked");
        let remaining_log_bytes = runtime.store.data().log_bytes.saturating_sub(record.len());
        runtime.store.data_mut().log_bytes = remaining_log_bytes;
        if !record.is_empty() {
            unsafe { ptr::copy_nonoverlapping(record.as_ptr(), out_ptr, record.len()); }
        }
        unsafe { *out_length = record.len(); }
        STATUS_OK
    })).unwrap_or(STATUS_INTERNAL)
}

/// Cancellation is cooperative and applies between calls only.
#[no_mangle]
pub extern "C" fn bemod_instance_cancel_between_calls(handle: u64) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if handle == 0 { return STATUS_INVALID_ARGUMENT; }
        let runtime = {
            let map = lock_unpoisoned(instances());
            match map.get(&handle) {
                Some(runtime) => Arc::clone(runtime),
                None => return STATUS_INVALID_HANDLE,
            }
        };
        lock_unpoisoned(&runtime).cancelled.store(true, Ordering::Release);
        STATUS_OK
    })).unwrap_or(STATUS_INTERNAL)
}

/// Removes the handle. An in-flight call retains its Arc until it returns.
#[no_mangle]
pub extern "C" fn bemod_instance_destroy(handle: u64) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if handle == 0 { return STATUS_INVALID_ARGUMENT; }
        let removed = lock_unpoisoned(instances()).remove(&handle);
        if let Some(runtime) = removed {
            lock_unpoisoned(&runtime).cancelled.store(true, Ordering::Release);
            STATUS_OK
        } else {
            STATUS_INVALID_HANDLE
        }
    })).unwrap_or(STATUS_INTERNAL)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn abi_version_is_stable() {
        assert_eq!(bemod_runtime_abi_version(), 3);
    }

    #[test]
    fn rejects_null_and_oversized_inputs_before_reading() {
        let mut handle = 99;
        assert_eq!(
            bemod_instance_create(std::ptr::null(), 8, DEFAULT_FUEL, 0, 64 * 1024 * 1024, &mut handle),
            STATUS_INVALID_ARGUMENT
        );
        assert_eq!(handle, 0);
        assert_eq!(
            bemod_instance_create(1usize as *const u8, MAX_MODULE_BYTES + 1, DEFAULT_FUEL,
                                  0, 64 * 1024 * 1024, &mut handle),
            STATUS_INVALID_ARGUMENT
        );
    }

    #[test]
    fn creates_calls_and_destroys_a_valid_no_import_module() {
        // (module (func (export "on_start")))
        let wasm: [u8; 38] = [
            0, 97, 115, 109, 1, 0, 0, 0,
            1, 4, 1, 96, 0, 0,
            3, 2, 1, 0,
            7, 12, 1, 8, 111, 110, 95, 115, 116, 97, 114, 116, 0, 0,
            10, 4, 1, 2, 0, 11,
        ];
        let mut handle = 0;
        assert_eq!(
            bemod_instance_create(wasm.as_ptr(), wasm.len(), DEFAULT_FUEL, 0, 64 * 1024 * 1024, &mut handle),
            STATUS_OK
        );
        assert_ne!(handle, 0);
        let export = b"on_start";
        let mut trap = 0;
        assert_eq!(bemod_instance_call(handle, export.as_ptr(), export.len(), &mut trap), STATUS_OK);
        assert_eq!(bemod_instance_destroy(handle), STATUS_OK);
        assert_eq!(bemod_instance_destroy(handle), STATUS_INVALID_HANDLE);
    }

    #[test]
    fn cancellation_between_calls_prevents_later_guest_calls() {
        // (module (func (export "on_start")))
        let wasm: [u8; 38] = [
            0, 97, 115, 109, 1, 0, 0, 0,
            1, 4, 1, 96, 0, 0,
            3, 2, 1, 0,
            7, 12, 1, 8, 111, 110, 95, 115, 116, 97, 114, 116, 0, 0,
            10, 4, 1, 2, 0, 11,
        ];
        let mut handle = 0;
        assert_eq!(
            bemod_instance_create(wasm.as_ptr(), wasm.len(), DEFAULT_FUEL, 0,
                                  64 * 1024 * 1024, &mut handle),
            STATUS_OK
        );
        assert_ne!(handle, 0);
        assert_eq!(bemod_instance_cancel_between_calls(handle), STATUS_OK);
        let export = b"on_start";
        let mut trap = 0;
        assert_eq!(
            bemod_instance_call(handle, export.as_ptr(), export.len(), &mut trap),
            STATUS_CANCELLED
        );
        assert_eq!(bemod_instance_destroy(handle), STATUS_OK);
        assert_eq!(bemod_instance_destroy(handle), STATUS_INVALID_HANDLE);
    }

    #[test]
    fn aggregate_reservation_rejects_cap_and_integer_overflow() {
        let counter = AtomicUsize::new(0);
        assert!(reserve(&counter, 100, 150));
        assert!(!reserve(&counter, 51, 150));
        assert!(!reserve(&counter, usize::MAX, usize::MAX));
        assert_eq!(counter.load(Ordering::Acquire), 100);
    }



    #[test]
    fn rejects_unknown_guest_imports_until_typed_host_dispatcher_exists() {
        // (module (type (func)) (import "env" "foo" (func (type 0))))
        let wasm: [u8; 27] = [
            0, 97, 115, 109, 1, 0, 0, 0,
            1, 4, 1, 96, 0, 0,
            2, 11, 1, 3, 101, 110, 118, 3, 102, 111, 111, 0, 0,
        ];
        let mut handle = 0;
        assert_eq!(
            bemod_instance_create(wasm.as_ptr(), wasm.len(), DEFAULT_FUEL, 0, 64 * 1024 * 1024, &mut handle),
            STATUS_IMPORT_REJECTED
        );
        assert_eq!(handle, 0);
    }

    #[test]
    fn rejects_guest_start_functions() {
        // (module (type (func)) (func (type 0)) (start 0))
        let wasm: [u8; 27] = [
            0, 97, 115, 109, 1, 0, 0, 0,
            1, 4, 1, 96, 0, 0,
            3, 2, 1, 0,
            8, 1, 0,
            10, 4, 1, 2, 0, 11,
        ];
        let mut handle = 0;
        assert_eq!(
            bemod_instance_create(wasm.as_ptr(), wasm.len(), DEFAULT_FUEL, 0, 64 * 1024 * 1024, &mut handle),
            STATUS_INVALID_MODULE
        );
        assert_eq!(handle, 0);
    }



    #[test]
    fn game_snapshot_import_requires_capability_and_accepts_bounded_snapshot() {
        // (import "bemod" "game_snapshot" (func (param i32 i32) (result i32)))
        // plus one memory and an on_start export that calls the import into guest memory.
        let wasm: Vec<u8> = [
            &[0, 97, 115, 109, 1, 0, 0, 0][..],
            &[1, 10, 2, 96, 2, 127, 127, 1, 127, 96, 0, 0][..],
            &[2, 23, 1, 5, 98, 101, 109, 111, 100, 13, 103, 97, 109, 101, 95, 115, 110, 97, 112, 115, 104, 111, 116, 0, 0][..],
            &[3, 2, 1, 1][..],
            &[5, 3, 1, 0, 1][..],
            &[7, 21, 2, 6, 109, 101, 109, 111, 114, 121, 2, 0, 8, 111, 110, 95, 115, 116, 97, 114, 116, 0, 1][..],
            &[10, 11, 1, 9, 0, 65, 0, 65, 32, 16, 0, 26, 11][..],
        ].concat();

        let mut rejected_handle = 0;
        assert_eq!(
            bemod_instance_create(wasm.as_ptr(), wasm.len(), DEFAULT_FUEL, 0, 64 * 1024 * 1024, &mut rejected_handle),
            STATUS_IMPORT_REJECTED
        );
        assert_eq!(rejected_handle, 0);

        let mut handle = 0;
        assert_eq!(
            bemod_instance_create(wasm.as_ptr(), wasm.len(), DEFAULT_FUEL, HOST_API_GAME_SNAPSHOT, 64 * 1024 * 1024, &mut handle),
            STATUS_OK
        );
        let snapshot = br#"{"tick":7,"player":{"x":1.0}}"#;
        assert_eq!(
            bemod_instance_set_game_snapshot(handle, snapshot.as_ptr(), snapshot.len()),
            STATUS_OK
        );
        let export = b"on_start";
        let mut trap = 0;
        assert_eq!(bemod_instance_call(handle, export.as_ptr(), export.len(), &mut trap), STATUS_OK);
        assert_eq!(bemod_instance_destroy(handle), STATUS_OK);
    }

    #[test]
    fn bounded_logging_host_import_is_callable_and_pollable() {
        // Module imports bemod.log(i32, i32) -> i32, exports memory and on_start,
        // and places the four bytes "test" at linear-memory offset zero.
        let wasm: Vec<u8> = [
            &[0, 97, 115, 109, 1, 0, 0, 0][..],
            &[1, 10, 2, 96, 2, 127, 127, 1, 127, 96, 0, 0][..],
            &[2, 13, 1, 5, 98, 101, 109, 111, 100, 3, 108, 111, 103, 0, 0][..],
            &[3, 2, 1, 1][..],
            &[5, 3, 1, 0, 1][..],
            &[7, 21, 2, 6, 109, 101, 109, 111, 114, 121, 2, 0, 8, 111, 110, 95, 115, 116, 97, 114, 116, 0, 1][..],
            &[10, 11, 1, 9, 0, 65, 0, 65, 4, 16, 0, 26, 11][..],
            &[11, 10, 1, 0, 65, 0, 11, 4, 116, 101, 115, 116][..],
        ].concat();
        let mut handle = 0;
        assert_eq!(
            bemod_instance_create(wasm.as_ptr(), wasm.len(), DEFAULT_FUEL, HOST_API_LOGGING, 64 * 1024 * 1024, &mut handle),
            STATUS_OK
        );
        let export = b"on_start";
        let mut trap = 0;
        assert_eq!(bemod_instance_call(handle, export.as_ptr(), export.len(), &mut trap), STATUS_OK);

        let mut output = [0u8; 8];
        let mut length = 0usize;
        assert_eq!(
            bemod_instance_read_log(handle, output.as_mut_ptr(), output.len(), &mut length),
            STATUS_OK
        );
        assert_eq!(&output[..length], b"test");
        assert_eq!(bemod_instance_read_log(handle, output.as_mut_ptr(), output.len(), &mut length), STATUS_NO_LOG);
        assert_eq!(bemod_instance_destroy(handle), STATUS_OK);
    }

    #[test]
    fn log_import_rejects_out_of_bounds_guest_memory() {
        // The same tiny logging module is admitted, but on_start calls bemod.log
        // with an offset beyond its single-page linear memory. The host returns
        // an error code without reading outside guest memory.
        let wasm: Vec<u8> = [
            &[0, 97, 115, 109, 1, 0, 0, 0][..],
            &[1, 10, 2, 96, 2, 127, 127, 1, 127, 96, 0, 0][..],
            &[2, 13, 1, 5, 98, 101, 109, 111, 100, 3, 108, 111, 103, 0, 0][..],
            &[3, 2, 1, 1][..],
            &[5, 3, 1, 0, 1][..],
            &[7, 21, 2, 6, 109, 101, 109, 111, 114, 121, 2, 0, 8, 111, 110, 95, 115, 116, 97, 114, 116, 0, 1][..],
            &[10, 13, 1, 11, 0, 65, 255, 255, 3, 65, 4, 16, 0, 26, 11][..],
        ].concat();
        let mut handle = 0;
        assert_eq!(
            bemod_instance_create(wasm.as_ptr(), wasm.len(), DEFAULT_FUEL, HOST_API_LOGGING, 64 * 1024 * 1024, &mut handle),
            STATUS_OK
        );
        let export = b"on_start";
        let mut trap = 0;
        assert_eq!(bemod_instance_call(handle, export.as_ptr(), export.len(), &mut trap), STATUS_OK);
        let mut length = 0usize;
        assert_eq!(bemod_instance_read_log(handle, std::ptr::null_mut(), 0, &mut length), STATUS_NO_LOG);
        assert_eq!(bemod_instance_destroy(handle), STATUS_OK);
    }

}
