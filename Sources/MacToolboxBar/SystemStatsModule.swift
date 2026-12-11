import AppKit
import Charts
import Darwin
import Foundation
import SwiftUI

struct ProcessItem: Identifiable, Hashable, Sendable {
    let id: Int32
    let pid: Int32
    let name: String
    let residentBytes: UInt64
    let footprintBytes: UInt64?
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
    @Published var memorySample: SystemMemorySample?
    @Published var processSampledAt: Date?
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

    @Published var history: [ResourceHistoryPoint] = []
    @Published var ownUsage: OwnResourceSample?
    @Published var ownCPU: Double?
    @Published var ownWakeups: Double?
    @Published var samplingSeconds: Double = UserDefaults.standard.object(forKey: "stats.samplingSeconds") as? Double ?? 2 {
        didSet {
            guard oldValue != samplingSeconds else { return }
            UserDefaults.standard.set(samplingSeconds, forKey: "stats.samplingSeconds")
            if timer != nil { stop(); start() }
        }
    }
    private var previousProcessSample: ProcessResourceSample?
    private var processTask: Task<Void, Never>?
    private var processWorker: Task<ProcessResourceSample, Never>?
    /// The full process sweep (proc_listpids over every pid) is far more
    /// expensive than the CPU/MEM numbers; at a 1s UI tick it ran constantly.
    private var lastProcessSampleAt: Date?
    private var processGeneration = 0
    private var prevCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNetBytes: (down: UInt64, up: UInt64)?
    private var prevNetTime: Date?
    private var timer: Timer?

    var view: AnyView { AnyView(SystemStatsView(module: self)) }

    func commands() -> [Command] {
        processes.prefix(5).map { p in
            Command(title: "Quit \(p.name)", keywords: ["kill", "process", "\(p.pid)"]) { [weak self] in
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
        // Registered in .common modes (not Timer.scheduledTimer's .default):
        // .default timers pause during scrolling, menu tracking and text
        // editing, which froze this card exactly while the user interacted.
        let t = Timer(timeInterval: max(1, samplingSeconds), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        processGeneration += 1; processTask?.cancel(); processWorker?.cancel()
        processTask = nil; previousProcessSample = nil; lastProcessSampleAt = nil
        prevCPUTicks = nil; prevNetBytes = nil; prevNetTime = nil
    }

    func update() {
        updateCPU()
        updateMemory()
        updateNetwork()
        sampleProcesses()
        let own = OwnResourceSample.read()
        if let own, let previous = ownUsage {
            ownCPU = ResourceRates.cpu(current: own.cpuNanoseconds, previous: previous.cpuNanoseconds, elapsed: own.uptime - previous.uptime)
            ownWakeups = ResourceRates.perSecond(current: own.wakeups, previous: previous.wakeups, elapsed: own.uptime - previous.uptime)
        } else { ownCPU = nil; ownWakeups = nil }
        ownUsage = own
        history.append(ResourceHistoryPoint(date: Date(), cpu: cpuUsage, memory: memoryPercent, ownMemory: own?.footprint))
        history.removeAll { $0.date < Date().addingTimeInterval(-900) }
        if history.count > 450 { history.removeFirst(history.count - 450) }
    }

    func terminate(pid: Int32) {
        if let app = NSRunningApplication(processIdentifier: pid) {
            if !app.terminate() { lastError = "The app declined to quit. Use Activity Monitor to force quit if needed." }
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
        defer { mach_port_deallocate(mach_task_self_, host) }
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
        guard let sample = SystemMemorySample.read() else { return }
        memorySample = sample; memoryUsed = sample.used; memoryTotal = sample.total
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

    private func sampleProcesses() {
        guard processTask == nil else { return }
        // The process sweep (proc_listpids + per-pid info over every process)
        // is the expensive part of a tick; at a 1s UI interval it ran
        // back-to-back. The CPU/MEM numbers still update every tick; the
        // process list refreshes at most every 4 seconds.
        let now = Date()
        if let lastProcessSampleAt, now.timeIntervalSince(lastProcessSampleAt) < 4 { return }
        lastProcessSampleAt = now
        let generation = processGeneration
        let worker = Task.detached(priority: .utility) { ProcessResourceSample.read() }
        processWorker = worker
        processTask = Task { [weak self] in
            let sample = await worker.value
            guard !Task.isCancelled, let self, generation == self.processGeneration else { return }
            let previous = self.previousProcessSample
            let items = sample.items.map { value in
                var item = value.item
                if let old = previous?.items.first(where: { $0.item.pid == item.pid && $0.started == value.started }), let previous {
                    item.cpuPercent = ResourceRates.cpu(current: value.cpuNanoseconds, previous: old.cpuNanoseconds, elapsed: sample.uptime - previous.uptime) ?? 0
                }
                return item
            }
            // @Published fires on every assignment, so skip unchanged lists
            // instead of invalidating the card (and competing with clicks
            // for the next main-thread transaction) on every sweep.
            let newProcesses = Array(items.sorted { ($0.footprintBytes ?? 0) > ($1.footprintBytes ?? 0) }.prefix(10))
            if newProcesses != self.processes { self.processes = newProcesses }
            let newTopCPU = previous == nil ? [] : Array(items.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(10))
            if newTopCPU != self.topCPU { self.topCPU = newTopCPU }
            self.previousProcessSample = sample
            self.processSampledAt = Date()
            self.processTask = nil; self.processWorker = nil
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
            Text("RAM used (estimate) \(formatBytes(module.memoryUsed)) / \(formatBytes(module.memoryTotal))")
                .font(.caption).foregroundStyle(.secondary)
            if let memory = module.memorySample {
                FlowLayout {
                    Text("Apps \(formatBytes(memory.app))")
                    Text("Wired \(formatBytes(memory.wired))")
                    Text("Compressed \(formatBytes(memory.compressed))")
                    Text("Other/system \(formatBytes(memory.other))")
                    Text("Cached \(formatBytes(memory.cached))")
                    Text("Free \(formatBytes(memory.free))")
                }.font(.caption2).foregroundStyle(.secondary)
            }

            DisclosureGroup("Trends and Mac Toolbox overhead") {
                VStack(alignment: .leading, spacing: 8) {
                    if module.history.count > 1 {
                        Chart(module.history) { point in
                            LineMark(x: .value("Time", point.date), y: .value("Percent", point.cpu), series: .value("Metric", "CPU"))
                                .foregroundStyle(by: .value("Metric", "CPU"))
                            LineMark(x: .value("Time", point.date), y: .value("Percent", point.memory), series: .value("Metric", "RAM"))
                                .foregroundStyle(by: .value("Metric", "RAM"))
                        }.chartYScale(domain: 0...100).frame(height: 120)
                    }
                    if let own = module.ownUsage {
                        Text("Mac Toolbox: \(formatBytes(own.footprint)) footprint · \(formatBytes(own.resident)) RSS")
                        Text("CPU \(module.ownCPU.map { String(format: "%.2f%%", $0) } ?? "Sampling…") · interrupt wakeups \(module.ownWakeups.map { String(format: "%.1f/s", $0) } ?? "Sampling…")")
                    } else { Text("App resource readings unavailable.") }
                    Picker("Refresh interval", selection: $module.samplingSeconds) {
                        Text("1 second").tag(1.0); Text("2 seconds").tag(2.0); Text("5 seconds").tag(5.0); Text("10 seconds").tag(10.0)
                    }
                    Text("CPU uses changes between samples; 100% is one core for processes. Interrupt wakeups are one kernel counter, not an energy score. History covers up to 15 minutes while enabled and stays in memory.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.font(.caption).padding(.top, 5)
            }.font(.caption)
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
                    Text(module.sortMode == .memory ? "Footprint" : "% CPU")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.trailing, 52)
                }
                VStack(spacing: 6) {
                    ForEach(module.currentProcesses) { item in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                Text("PID \(item.pid)").font(.caption2).foregroundStyle(.tertiary)
                            }
                            Spacer(minLength: 8)
                            Text(module.sortMode == .memory
                                 ? item.footprintBytes.map(formatBytes) ?? "Unavailable"
                                 : String(format: "%.1f%%", item.cpuPercent))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Button("Quit") { module.terminate(pid: item.pid) }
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
            Text("Process memory uses physical footprint, as in Activity Monitor. RSS is available in Details. Only accessible processes are listed; samples refresh every \(Int(max(1, module.samplingSeconds))) seconds.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
