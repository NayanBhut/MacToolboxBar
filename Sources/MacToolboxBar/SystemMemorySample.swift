import Darwin
import Foundation

/// Public VM counters are not one atomic snapshot. Keep cached and genuinely
/// free pages separate; speculative pages are already included in free_count.
struct SystemMemorySample: Sendable {
    let date: Date
    let total: UInt64
    let used: UInt64
    let app: UInt64
    let wired: UInt64
    let compressed: UInt64
    let cached: UInt64
    let free: UInt64
    var other: UInt64 { used > app + wired + compressed ? used - app - wired - compressed : 0 }

    init(stats: vm_statistics64, pageSize: UInt64, total: UInt64, date: Date = Date()) {
        self.date = date; self.total = total
        func subtract(_ a: UInt64, _ b: UInt64) -> UInt64 { a > b ? a - b : 0 }
        app = subtract(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count)) * pageSize
        wired = UInt64(stats.wire_count) * pageSize
        compressed = UInt64(stats.compressor_page_count) * pageSize
        cached = min(total, (UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) * pageSize)
        free = min(total - cached, subtract(UInt64(stats.free_count), UInt64(stats.speculative_count)) * pageSize)
        used = total - cached - free
    }
    static func read() -> Self? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Self(stats: stats, pageSize: UInt64(getpagesize()), total: ProcessInfo.processInfo.physicalMemory)
    }
}
