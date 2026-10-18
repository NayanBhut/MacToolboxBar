import AppKit
import Darwin
import Foundation
import SwiftUI

struct ProcessItem: Identifiable, Hashable {
    let id: Int32
    let pid: Int32
    let name: String
    let residentBytes: UInt64
    var cpuPercent: Double = 0
}

enum ProcessSortMode: String, CaseIterable, Identifiable {
    case memory = "Memory"
    case cpu = "CPU"
    var id: String { rawValue }
}

@MainActor
final class SystemStatsModule: Module, ObservableObject {
    let id = "system.stats"
    let title = "System Stats"
    let symbol = "gauge.with.dots.needle.67percent"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { String(format: "CPU %.0f%%  MEM %.0f%%", cpuUsage, memoryPercent) }

    @Published var cpuUsage: Double = 0
    @Published var memoryUsed: UInt64 = 0
    @Published var memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    @Published var netDownRate: Double = 0
    @Published var netUpRate: Double = 0
    @Published var processes: [ProcessItem] = []
    @Published var topCPU: [ProcessItem] = []
    @Published var sortMode: ProcessSortMode = .memory
    @Published var lastError: String = ""

    var currentProcesses: [ProcessItem] {
        sortMode == .memory ? processes : topCPU
    }

    var memoryPercent: Double {
        guard memoryTotal > 0 else { return 0 }
        return Double(memoryUsed) / Double(memoryTotal) * 100
    }

    private var prevCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNetBytes: (down: UInt64, up: UInt64)?
    private var prevNetTime: Date?
    private var timer: Timer?

    var view: AnyView { AnyView(SystemStatsView(module: self)) }

    func commands() -> [Command] {
        processes.prefix(5).map { p in
            Command(title: "Kill \(p.name)", keywords: ["kill", "process", "\(p.pid)"]) { [weak self] in
                self?.terminate(pid: p.pid)
            }
        } + [
            Command(title: "Refresh system stats", keywords: ["memory", "ram", "cpu", "stats"]) { [weak self] in
                self?.update()
            }
        ]
    }

    func start() {
        guard timer == nil else { return }
        update()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func update() {
        updateCPU()
        updateMemory()
        updateNetwork()
        updateProcesses()
        updateCPUProcesses()
    }

    func terminate(pid: Int32) {
        if let app = NSRunningApplication(processIdentifier: pid) {
            if !app.terminate() { _ = kill(pid, SIGKILL) }
        } else {
            if kill(pid, SIGTERM) != 0 {
                lastError = "Could not terminate PID \(pid): \(String(cString: strerror(errno)))"
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.update() }
    }

    private func updateCPU() {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        let kr = withUnsafeMutablePointer(to: &load) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { p in
                host_statistics(host, HOST_CPU_LOAD_INFO, p, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }
        let user = UInt64(load.cpu_ticks.0)
        let system = UInt64(load.cpu_ticks.1)
        let idle = UInt64(load.cpu_ticks.2)
        let nice = UInt64(load.cpu_ticks.3)

        if let prev = prevCPUTicks {
            let du = user - prev.user
            let ds = system - prev.system
            let di = idle - prev.idle
            let dn = nice - prev.nice
            let total = du + ds + di + dn
            if total > 0 {
                cpuUsage = Double(du + ds + dn) / Double(total) * 100.0
            }
        }
        prevCPUTicks = (user, system, idle, nice)
    }

    private func updateMemory() {
        let host = mach_host_self()
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { p in
                host_statistics64(host, HOST_VM_INFO64, p, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }
        let page = UInt64(getpagesize())
        let usedPages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        memoryUsed = usedPages * page
        if memoryUsed > memoryTotal { memoryUsed = memoryTotal }
    }

    private func updateNetwork() {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return }
        defer { freeifaddrs(ifaddr) }
        var down: UInt64 = 0; var up: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let iface = current.pointee
            if let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK) {
                let name = String(cString: iface.ifa_name)
                if name != "lo0", let dataPtr = iface.ifa_data {
                    let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    down += UInt64(data.ifi_ibytes)
                    up += UInt64(data.ifi_obytes)
                }
            }
            ptr = iface.ifa_next
        }
        let now = Date()
        if let prev = prevNetBytes, let prevTime = prevNetTime {
            let dt = now.timeIntervalSince(prevTime)
            if dt > 0 {
                let downDelta = down >= prev.down ? down - prev.down : 0
                let upDelta = up >= prev.up ? up - prev.up : 0
                netDownRate = Double(downDelta) / dt
                netUpRate = Double(upDelta) / dt
            }
        }
        prevNetBytes = (down, up)
        prevNetTime = now
    }

    private func updateProcesses() {
        let bufSize = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard bufSize > 0 else { return }
        let count = Int(bufSize) / MemoryLayout<pid_t>.size
        var pids = [pid_t](repeating: 0, count: count)
        let actual = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard actual > 0 else { return }
        let actualCount = Int(actual) / MemoryLayout<pid_t>.size
        var items: [ProcessItem] = []
        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var info = proc_taskinfo()
            let size = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size))
            guard size == MemoryLayout<proc_taskinfo>.size else { continue }
            var nameBuf = [CChar](repeating: 0, count: 256)
            proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            var name = String(cString: nameBuf)
            if name.isEmpty {
                name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
            }
            items.append(ProcessItem(id: pid, pid: pid, name: name, residentBytes: info.pti_resident_size))
        }
        items.sort { $0.residentBytes > $1.residentBytes }
        processes = Array(items.prefix(10))
    }

    private func updateCPUProcesses() {
        ShellRunner.run("ps -Aceo pid,pcpu,rss,comm") { [weak self] out in
            guard let self else { return }
            var items: [ProcessItem] = []
            for line in out.split(separator: "\n").dropFirst() {
                let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
                guard parts.count >= 4,
                      let pid = Int32(parts[0]),
                      let cpu = Double(parts[1]) else { continue }
                let rssKB = UInt64(parts[2]) ?? 0
                let name = String(parts[3]).trimmingCharacters(in: .whitespaces)
                items.append(ProcessItem(
                    id: pid,
                    pid: pid,
                    name: name,
                    residentBytes: rssKB * 1024,
                    cpuPercent: cpu
                ))
            }
            self.topCPU = Array(items.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(10))
        }
    }
}

struct SystemStatsView: View {
    @ObservedObject var module: SystemStatsModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                MiniStat(title: "CPU", value: String(format: "%.1f%%", module.cpuUsage))
                MiniStat(title: "RAM", value: String(format: "%.1f%%", module.memoryPercent))
                MiniStat(title: "Down", value: formatRate(module.netDownRate))
                MiniStat(title: "Up", value: formatRate(module.netUpRate))
            }
            Text("RAM \(formatBytes(module.memoryUsed)) / \(formatBytes(module.memoryTotal))")
                .font(.caption).foregroundStyle(.secondary)

            Picker("Sort by", selection: $module.sortMode) {
                ForEach(ProcessSortMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if !module.currentProcesses.isEmpty {
                HStack {
                    Text("Process")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text(module.sortMode == .memory ? "Memory" : "% CPU")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.trailing, 52)
                }
                VStack(spacing: 6) {
                    ForEach(module.currentProcesses) { item in
                        HStack(spacing: 10) {
                            Text(item.name)
                                .font(.system(size: 12))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text(module.sortMode == .memory
                                 ? formatBytes(item.residentBytes)
                                 : String(format: "%.1f%%", item.cpuPercent))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Button("Kill") { module.terminate(pid: item.pid) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.045))
                        )
                    }
                }
            }
            if !module.lastError.isEmpty {
                Text(module.lastError).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func formatRate(_ bps: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bps), countStyle: .binary) + "/s"
    }
    private func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
    }
}

struct MiniStat: View {
    let title: String
    let value: String
    var body: some View {
        VStack {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption).bold()
        }
        .frame(maxWidth: .infinity)
        .padding(4)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(6)
    }
}
