import AppKit
import Foundation
import IOKit.ps

struct SleepBatteryReading: Codable, Sendable {
    let percent: Int?
    let source: String?
}
struct RecordedPowerEvent: Codable, Sendable {
    let date: Date
    let kind: String
    let battery: SleepBatteryReading
}
enum PowerEventStore {
    private static let lock = NSLock()
    private static func file() throws -> URL { try InspectionSupport.storageDirectory().appendingPathComponent("power-events.json") }
    private static func load(_ url: URL) throws -> [RecordedPowerEvent] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([RecordedPowerEvent].self, from: Data(contentsOf: url))
    }
    static func read() throws -> [RecordedPowerEvent] {
        lock.lock(); defer { lock.unlock() }
        return try load(file())
    }
    static func record(_ kind: String) throws {
        lock.lock(); defer { lock.unlock() }
        let url = try file()
        var events = try load(url)
        events.append(RecordedPowerEvent(date: Date(), kind: kind, battery: SleepDetectiveCollector.battery()))
        try JSONEncoder().encode(Array(events.suffix(500))).write(to: url, options: .atomic)
    }
}
@MainActor
final class SleepDetectiveModule: InspectionModule {
    private var observers: [NSObjectProtocol] = []
    init() {
        super.init(id: "system.sleepdetective", title: "Sleep & Battery Detective", symbol: "moon.zzz.fill",
                   info: "Explain current sleep blockers and recent wake activity. Records sleep / wake battery samples locally while this tool is enabled.",
                   optionPrompt: "Power-log history in hours (1–72)", collect: SleepDetectiveCollector.collect)
        if option.isEmpty { option = "24" }
    }
    override func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for (name, kind) in [(NSWorkspace.willSleepNotification, "Sleep"), (NSWorkspace.didWakeNotification, "Wake")] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                do { try PowerEventStore.record(kind) }
                catch { Task { @MainActor in self?.status = "Power-event recording failed: \(error.localizedDescription)" } }
            })
        }
    }
    override func stop() {
        super.stop()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
    }
}
enum SleepDetectiveCollector {
    static func battery() -> SleepBatteryReading {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return SleepBatteryReading(percent: nil, source: nil)
        }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let current = info[kIOPSCurrentCapacityKey] as? Int
            let max = info[kIOPSMaxCapacityKey] as? Int
            let percent = current.flatMap { value in max.flatMap { $0 > 0 ? Int((Double(value) / Double($0) * 100).rounded()) : nil } }
            return SleepBatteryReading(percent: percent, source: info[kIOPSPowerSourceStateKey] as? String)
        }
        return SleepBatteryReading(percent: nil, source: nil)
    }
    static func logEvents(_ output: String, since: Date) -> [(Date, String)] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return output.components(separatedBy: .newlines).compactMap { line in
            guard line.count >= 25, let date = format.date(from: String(line.prefix(25))), date >= since else { return nil }
            let content = String(line.dropFirst(25)).trimmingCharacters(in: .whitespaces)
            guard content.range(of: "(^|\\s)(Sleep|Wake|DarkWake|WakeRequests|WakeReason)(\\s|:|$)", options: .regularExpression) != nil else { return nil }
            return (date, content)
        }.sorted { $0.0 < $1.0 }
    }
    static func sleepIntervals(_ events: [RecordedPowerEvent]) -> [String] {
        var sleep: RecordedPowerEvent?
        var result: [String] = []
        for event in events.sorted(by: { $0.date < $1.date }) {
            if event.kind == "Sleep" { sleep = event }
            if event.kind == "Wake", let start = sleep {
                let hours = event.date.timeIntervalSince(start.date) / 3600
                var delta = "Battery change unavailable."
                if let first = start.battery.percent, let last = event.battery.percent {
                    delta = "\(first)% → \(last)% (\(last >= first ? "+" : "−")\(abs(last - first)) percentage points)"
                    if start.battery.source != kIOPSBatteryPowerValue || event.battery.source != kIOPSBatteryPowerValue { delta += "; external power was present at an endpoint" }
                }
                result.append("\(start.date.formatted()) → \(event.date.formatted())\n\(String(format: "%.2f", hours)) h · \(delta)")
                sleep = nil
            }
        }
        return result
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        guard let hours = Int(request.option), (1...72).contains(hours) else { return InspectionReport(summary: "Enter a history window from 1 to 72 hours.") }
        var report = InspectionReport(summary: "Sleep / wake inspection for the last \(hours) hours.")
        let since = Date().addingTimeInterval(-Double(hours) * 3600)
        let current = battery()
        report.add("Battery now", "Charge: \(current.percent.map { "\($0)%" } ?? "No internal battery reading")\nSource: \(current.source ?? "Unavailable")", expanded: true)
        let assertions = report.probe("All current power assertions", "/usr/bin/pmset", ["-g", "assertions"])
        let blockers = assertions.output.components(separatedBy: .newlines).filter { line in
            line.contains("pid ") && ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "PreventSystemSleep", "NoIdleSleepAssertion"].contains(where: line.contains)
        }
        report.add("Current process sleep blockers", blockers.isEmpty ? (assertions.succeeded ? "No recognized process sleep-prevention assertion in this sample." : "Unavailable; power assertion query failed.") : blockers.joined(separator: "\n\n"), expanded: true)
        let log = DiagnosticCommand.run("/usr/bin/pmset", ["-g", "log"], timeout: 12, tailOutput: true)
        if !log.succeeded { report.warnings.append("Power log could not be fully read: \(log.timedOut ? "timed out" : "exit \(log.exitCode)").") }
        if log.output.contains("older output omitted") { report.warnings.append("The power log was limited to its most recent 256 KiB. The requested time window may be only partially covered.") }
        let timeline = logEvents(log.output, since: since)
        report.add("Reported sleep / wake timeline", timeline.isEmpty ? "No readable sleep / wake events in the available log window. This does not prove that no wake occurred." : timeline.suffix(100).map { "\($0.0.formatted()) · \($0.1)" }.joined(separator: "\n\n"), expanded: true)
        do {
            // Keep at most one scan marker per inspection; only sleep/wake events form intervals.
            try PowerEventStore.record("Inspection")
            let allEvents = try PowerEventStore.read()
            let recorded = allEvents.filter { $0.date >= since }
            let intervals = sleepIntervals(allEvents).suffix(50)
            report.add("Locally recorded sleep intervals", intervals.isEmpty ? "No complete interval recorded yet. Leave this tool enabled through a sleep / wake cycle, then inspect again." : intervals.joined(separator: "\n\n"), expanded: true)
            report.add("Local battery samples", recorded.suffix(100).map { "\($0.date.formatted()) · \($0.kind) · \($0.battery.percent.map { "\($0)%" } ?? "unavailable") · \($0.battery.source ?? "unknown source")" }.joined(separator: "\n"))
        } catch { report.warnings.append("Local timeline storage failed: \(error.localizedDescription)") }
        report.summary = "\(blockers.count) current sleep-blocking assertion(s) · \(timeline.count) log event(s) in the available \(hours)-hour window."
        report.add("Interpretation", "Power-log reasons are reported by macOS, not inferred causes. Current sleep blockers do not prove who caused an earlier wake. Local battery samples are recorded at sleep / wake notifications only while this app is running with the module enabled; some dark wakes do not issue those notifications. Battery percentage changes are not per-app energy measurements. Up to 500 local events are retained. Log events above are limited to 100; recorded intervals show up to 50 retained intervals, which may start before the chosen log window. No sleep settings are changed.")
        return report
    }
}
