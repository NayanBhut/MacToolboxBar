import Darwin
import Foundation

struct ResourceHistoryPoint: Identifiable {
    let date: Date
    let cpu: Double
    let memory: Double
    let ownMemory: UInt64?
    var id: Date { date }
}

enum ResourceRates {
    static func perSecond(current: UInt64, previous: UInt64, elapsed: Double) -> Double? {
        guard elapsed > 0, elapsed.isFinite, current >= previous else { return nil }
        return Double(current - previous) / elapsed
    }
    static func cpu(current: UInt64, previous: UInt64, elapsed: Double) -> Double? {
        perSecond(current: current, previous: previous, elapsed: elapsed).map { $0 / 1_000_000_000 * 100 }
    }
}

struct OwnResourceSample: Sendable {
    let uptime: Double
    let cpuNanoseconds: UInt64
    let footprint: UInt64
    let resident: UInt64
    let wakeups: UInt64
    static func read() -> Self? {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V2, $0) }
        }
        guard result == 0 else { return nil }
        return Self(uptime: ProcessInfo.processInfo.systemUptime, cpuNanoseconds: usage.ri_user_time + usage.ri_system_time,
                    footprint: usage.ri_phys_footprint, resident: usage.ri_resident_size, wakeups: usage.ri_interrupt_wkups)
    }
}

struct ProcessResourceSample: Sendable {
    struct Entry: Sendable {
        let item: ProcessItem
        let cpuNanoseconds: UInt64
        let started: UInt64
    }
    let uptime: Double
    let items: [Entry]
    static func read() -> Self {
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        var pids = [pid_t](repeating: 0, count: max(0, Int(bytes) / MemoryLayout<pid_t>.size) + 128)
        let size = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var items: [Entry] = []
        for pid in pids.prefix(max(0, Int(size) / MemoryLayout<pid_t>.size)) where pid > 0 {
            if Task.isCancelled { break }
            var task = proc_taskinfo(); var bsd = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, Int32(MemoryLayout.size(ofValue: task))) == MemoryLayout.size(ofValue: task),
                  proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout.size(ofValue: bsd))) == MemoryLayout.size(ofValue: bsd) else { continue }
            var name = [CChar](repeating: 0, count: 256)
            proc_name(pid, &name, UInt32(name.count))
            var usage = rusage_info_v2()
            let usageResult = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            items.append(Entry(item: ProcessItem(id: pid, pid: pid, name: String(cString: name), residentBytes: task.pti_resident_size,
                                               footprintBytes: usageResult == 0 ? usage.ri_phys_footprint : nil),
                               cpuNanoseconds: task.pti_total_user + task.pti_total_system,
                               started: bsd.pbi_start_tvsec * 1_000_000 + bsd.pbi_start_tvusec))
        }
        return Self(uptime: ProcessInfo.processInfo.systemUptime, items: items)
    }
}
