import Foundation
#if canImport(Darwin) && canImport(Mach)
import Darwin
import Mach

/// Reads the current process physical footprint through the public Darwin task
/// information API. In the Minecraft host this includes the host process, but
/// it is not a per-MOD or per-Minecraft-subsystem allocation breakdown.
public enum BeModProcessMemoryMetrics {
    public static func physicalFootprintBytes() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(
                    mach_task_self_,
                    task_flavor_t(TASK_VM_INFO),
                    $0,
                    &count
                )
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return UInt64(info.phys_footprint)
    }
}
#else
/// Unsupported platforms report no value rather than substituting total device RAM.
public enum BeModProcessMemoryMetrics {
    public static func physicalFootprintBytes() -> UInt64? { nil }
}
#endif
