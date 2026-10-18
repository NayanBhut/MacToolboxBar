import AppKit
import ApplicationServices
import EventKit
import Foundation
import SwiftUI

struct DetailSection: Identifiable, Sendable {
    let title: String
    let text: String
    var id: String { title }
}
struct DetailProbe: Sendable {
    let title: String
    let executable: String
    let arguments: [String]
    var timeout: TimeInterval = 8
}

@MainActor
final class ToolDetailsModel: ObservableObject {
    @Published var sections: [DetailSection] = []
    @Published var loading = false
    @Published var sampledAt: Date?
    private var task: Task<Void, Never>?
    private var generation = 0
    func cancel() { generation += 1; task?.cancel(); loading = false }
    func refresh(_ module: any Module) {
        cancel()
        loading = true
        let currentGeneration = generation
        sections = Self.snapshot(module)
        sampledAt = Date()
        let probes = Self.probes(module)
        task = Task { [weak self] in
            for probe in probes {
                guard !Task.isCancelled else { return }
                let section = await Task.detached {
                    let result = DiagnosticCommand.run(probe.executable, probe.arguments, timeout: probe.timeout)
                    let state = result.timedOut ? "Timed out" : result.succeeded ? "Measured" : "Unavailable (exit \(result.exitCode))"
                    let source = ([probe.executable] + probe.arguments).joined(separator: " ")
                    return DetailSection(title: probe.title, text: "\(state) · \(source)\n\n\(result.output.isEmpty ? "No output returned." : result.output)")
                }.value
                guard !Task.isCancelled, let self, self.generation == currentGeneration else { return }
                self.sections.append(section)
            }
            guard let self, self.generation == currentGeneration else { return }
            self.loading = false
        }
    }
    var report: String {
        "Sample started: \(sampledAt?.formatted() ?? "Not sampled")\n\n" + sections.map { "\($0.title)\n\($0.text)" }.joined(separator: "\n\n")
    }
    private static func bytes(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: n), countStyle: .memory) }
    private static func textStats(_ text: String) -> String {
        "Characters: \(text.count)\nUTF-8 bytes: \(text.utf8.count)\nWords: \(text.split(whereSeparator: \.isWhitespace).count)\nLines: \(text.isEmpty ? 0 : text.components(separatedBy: .newlines).count)"
    }
    private static func listed(_ lines: [String]) -> String { lines.isEmpty ? "No results in the card yet. Use the tool's Refresh / Measure action to collect data." : lines.joined(separator: "\n") }
    static func snapshot(_ module: any Module) -> [DetailSection] {
        var sections: [DetailSection] = []
        func add(_ title: String, _ text: String) { sections.append(DetailSection(title: title, text: text)) }
        add("About these readings", "\(moduleInfo[module.id] ?? module.info)\n\nCard values reflect the tool's current stored readings. Refresh the original tool to update those readings. System probes are collected when this panel opens or refreshes; their sources and failures are shown alongside the data.")
        switch module {
        case let m as BinaryClockModule:
            add("Binary clock", "Current display: \(m.reading.text)\nZone: \(TimeZone.autoupdatingCurrent.identifier)\n24-hour time: \(m.use24Hour)\nColor: \(m.colorName)\nMenu bar display: \(m.showInMenuBar)\nDesktop window visible: \(m.desktopVisible)\nKeep above other windows: \(m.keepOnTop)\n\nSix binary-coded decimal columns, with row weights 8, 4, 2 and 1. Time comes directly from the system clock and refreshes at whole-second boundaries.")
            add("Stopwatch", "Elapsed: \(m.stopwatchText)\nRunning: \(m.stopwatch.isRunning)\nUses ContinuousClock, includes system sleep, and is independent of wall-clock edits. Session only; disabling the tool pauses it.")
        case let m as FileCompareModule:
            add("Comparison status", "\(m.job.result?.summary ?? m.job.status)\nLeft: \(m.left)\nRight: \(m.right)\nCompared text is omitted from this diagnostic view.")
        case let m as TextWorkbenchModule:
            add("Transformation metadata", "Operation: \(m.operation.rawValue)\nInput bytes: \(m.input.utf8.count)\nOutput bytes: \(m.job.result?.utf8.count ?? 0)\nConfidential output marker: \(m.privateOutput)\nText contents are omitted from this diagnostic view.")
        case let m as BulkRenameModule:
            add("Rename state", "Selected files: \(m.paths.count)\nUndo records: \(m.undoChanges.count)\n\(m.operationStatus)\nNo rename is performed from Details.")
        case let m as StorageExplorerModule:
            add("Storage scan", "\(m.job.result?.scanned ?? 0) entries scanned\nRoot: \(m.job.result?.root ?? "No scan")\n\(m.job.result?.notices.joined(separator: "\n") ?? m.job.status)")
        case let m as InspectionModule:
            add("Latest inspection", m.report?.text ?? "No inspection yet. Choose any required input, then use Inspect in this tool.")
        case let m as SystemStatsModule:
            add("Current system sample", "CPU: \(String(format: "%.1f%%", m.cpuUsage))\nRAM used (physical minus free and cached): \(bytes(m.memoryUsed)) / \(bytes(m.memoryTotal))\nDownload: \(bytes(UInt64(max(0, m.netDownRate))))/s\nUpload: \(bytes(UInt64(max(0, m.netUpRate))))/s\n\nPublic VM counters are sampled separately; small differences from Activity Monitor are possible. Other/system is the unclassified residual, not additional app memory. Interface totals can include VPN / virtual traffic.")
            if let sample = m.memorySample {
                add("RAM breakdown", "Apps: \(bytes(sample.app))\nWired: \(bytes(sample.wired))\nCompressed: \(bytes(sample.compressed))\nOther/system: \(bytes(sample.other))\nCached: \(bytes(sample.cached))\nFree: \(bytes(sample.free))\nSampled: \(sample.date.formatted())")
            }
            add("Top physical footprint processes", listed(m.processes.map { "PID \($0.pid) · \($0.name) · footprint \($0.footprintBytes.map(bytes) ?? "Unavailable") · RSS \(bytes($0.residentBytes))" }))
            add("Top CPU processes", listed(m.topCPU.map { "PID \($0.pid) · \($0.name) · \(String(format: "%.1f%%", $0.cpuPercent)) CPU · \(bytes($0.residentBytes)) RSS" }))
            add("How to read process usage", "The Memory ranking uses physical footprint from proc_pid_rusage, the memory metric used by Activity Monitor. RSS is shown separately here; it includes shared resident pages and should not be summed as total used RAM. Missing footprints remain unavailable. CPU is sampled from per-process counter changes; the first interval is not ranked. 100% represents one logical CPU and multithreaded processes can exceed it.\nProcess sample: \(m.processSampledAt?.formatted() ?? "Not sampled")")
        case let m as DisplayModule:
            add("Connected displays", listed(m.displays.map { "\($0.name)\n\($0.details)" }))
            add("Display control scope", m.info + "\n" + m.status)
        case let m as BrowserTabsModule:
            add("Browser sample", "Last browser refresh: \(m.sampledAt?.formatted() ?? "Not sampled")\n\(m.tabs.count) tabs listed · \(m.processes.count) browser / WebKit processes\n\(m.heaps.count) connected page heaps\n\nRSS is measured per process. No average-per-tab RAM estimate is presented. JS heap is only part of memory and can be shared within an isolate.")
            let groups = Dictionary(grouping: m.tabs, by: \.domain)
            add("Browser-displayed tab memory", m.memoryLabelStatus.isEmpty ? "Not read. Enable the Accessibility option and Refresh in Browser Tabs." : m.memoryLabelStatus)
            add("Domains by tab count", listed(groups.keys.sorted { groups[$0]!.count > groups[$1]!.count }.map { "\($0): \(groups[$0]!.count) tabs" }))
            let duplicates = Dictionary(grouping: m.tabs, by: \.url).filter { $0.value.count > 1 }.sorted { $0.value.count > $1.value.count }.map { "\($0.value.count) copies · \($0.key)" }
            add("Duplicate URLs", duplicates.isEmpty ? (m.sampledAt == nil ? "Refresh Browser Tabs to check duplicates." : "No duplicate URLs in the latest browser sample.") : duplicates.joined(separator: "\n"))
            add("CPU interpretation", "Process CPU percentages are ps lifetime averages, rather than interval samples. 100% represents one logical CPU; multithreaded processes can exceed it.")
            add("Process readings", listed(m.processes.map { "PID \($0.id) · parent \($0.parent) · \($0.browser ?? "unassigned") · \($0.role) · \(bytes($0.bytes)) RSS · \(String(format: "%.1f%%", $0.cpu)) CPU · \($0.name)" }))
        case let m as DiskUsageModule:
            add("Volumes", listed(m.volumes.map { "\($0.name)\n\(bytes($0.used)) used · \(bytes($0.free)) free · \(bytes($0.total)) total · \(String(format: "%.1f%%", $0.usedPercent * 100))" }))
            add("Measured home folders", listed(m.folders.map { "\($0.path): \(bytes($0.bytes))" }))
            add("Storage interpretation", "APFS volumes can share the same container capacity; do not sum their free space. Folder sizes do not necessarily equal reclaimable physical storage because of clones, snapshots and purgeable files.")
        case let m as BatteryModule:
            add("Battery sample", "Charge: \(m.charge)\nPower source: \(m.source)\nTime remaining: \(m.timeRemaining)\nCycles: \(m.cycles)\nHealth: \(m.health)\n\nBattery estimates depend on current workload. Desktops may expose no internal battery.")
        case let m as NetworkInfoModule:
            add("Network sample", "Wi-Fi: \(m.wifi)\nLocal IP: \(m.localIP)\nPublic IP: \(m.publicIP)\n\nPublic IP is from the tool's latest lookup. Routes and DNS below reflect the current Mac, including VPNs.")
        case let m as SpeedTestModule:
            add("Recorded speed tests", listed(m.history.map { "\($0.date.formatted()) · ↓ \(String(format: "%.2f", $0.downMbps)) Mbps · ↑ \(String(format: "%.2f", $0.upMbps)) Mbps" }))
            if !m.history.isEmpty {
                add("History summary", "\(m.history.count) recorded tests\nMean download: \(String(format: "%.2f", m.history.reduce(0) { $0 + $1.downMbps } / Double(m.history.count))) Mbps\nMean upload: \(String(format: "%.2f", m.history.reduce(0) { $0 + $1.upMbps } / Double(m.history.count))) Mbps")
            }
            add("Latest raw result", m.output.isEmpty ? "No test run yet. Run Speed Test to measure throughput and responsiveness." : m.output)
        case let m as PingModule:
            add("Reachability result", "Target: \(m.host)\n\n\(m.output.isEmpty ? "No ping collected yet." : m.output)\n\nICMP loss does not establish application downtime; hosts and firewalls can block or deprioritize ping.")
        case let m as PortProcessModule:
            let unique = Dictionary(grouping: m.entries, by: \.pid)
            add("Listening process summary", "\(m.entries.count) listening socket rows · \(unique.count) unique PIDs\nUnique process RSS: \(bytes(UInt64(unique.values.compactMap { $0.first?.memoryMB }.reduce(0, +)) * 1_048_576))\n\n\(listed(m.entries.map { "PID \($0.pid) · \($0.command) · \($0.address):\($0.port) · \($0.memoryMB) MiB RSS" }))")
            add("Socket scope", "The card lists listening TCP sockets. The probe below also includes UDP endpoints, PID, protocol, address and listening state. One process may own several sockets; its RSS should only be counted once.")
            if !m.lastError.isEmpty { add("Latest tool error", m.lastError) }
        case let m as DockerModule:
            add("Container snapshot", listed(m.containers.map { "\($0.name): \($0.status)" }))
            add("Container metrics", "CPU, memory / limit, network I/O, block I/O and PID counts below come from docker stats. They are container cgroup metrics inside Docker's VM and do not equal the Docker Desktop app's Mac RSS.")
        case let m as GitDashboardModule:
            add("Repositories", listed(m.repos.map { "\($0.path)\nBranch: \($0.branch) · changed entries: \($0.dirty)\nLast commit: \($0.lastCommit)" }))
            add("Scan scope", "The current dashboard searches ~/Projects, three directories deep, for .git directories. Worktrees using .git files and repositories elsewhere are outside that scan. No remote fetch is performed by this details view.")
        case let m as HomebrewModule:
            add("Latest package / service output", m.output.isEmpty ? "No card results collected yet." : m.output)
        case let m as AppUninstallerModule:
            add("Installed app metadata", listed(m.filtered.map { app in
                let bundle = Bundle(path: app.path)
                let version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown version"
                let build = bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown build"
                return "\(app.name) · \(version) (\(build))\n\(bundle?.bundleIdentifier ?? "No bundle identifier")\n\(app.path)"
            }))
            add("App scan scope", "\(m.apps.count) apps in the current scan · \(m.filtered.count) match the card's search. Scan scope: direct children of /Applications and ~/Applications. The running-app probe below shows PIDs and resource use. Related-file names alone do not prove that files are safe to remove.")
        case let m as DevCacheModule:
            add("Cache paths and last measurements", listed(m.targets.map { "\($0.0)\n\($0.1)\nLast size: \(m.sizes[$0.0] ?? "Not measured")" }))
            add("Reclaiming space", "Sizes are cached card readings. Use Measure to scan again. Toolchains recreate caches, so the next build or package operation may take longer.")
        case let m as DeepCleanModule:
            add("Cleanup targets", listed(m.targets.map { "\($0.name)\n\($0.path)\n\($0.bytes.map(bytes) ?? "Not measured")" }))
            add("Measured target total", "\(bytes(m.targets.compactMap(\.bytes).reduce(0, +))) across \(m.targets.filter { $0.bytes != nil }.count) measured targets. Unmeasured targets are excluded. Overlapping directories can inflate totals.")
        case let m as TrashModule:
            add("Trash sample", "Latest measured size: \(m.sizeText)\n\(m.status)\n\nThe card measures ~/.Trash. External-volume Trash folders are outside that measurement.")
        case let m as MoleCleanerModule:
            add("Latest Mole output", m.output.isEmpty ? "No Mole result collected. Use Dry Run to preview candidate files." : m.output)
        case let m as LaunchAgentsModule:
            add("Agent files", listed(m.agents.map { "\($0.name)\n\($0.path)\nCard enabled flag: \($0.enabled ? "yes" : "no")" }))
            add("Loaded jobs", "The launchctl probe reports loaded user jobs, PID and last exit code. A plist file's presence does not prove its job is running; a job can also be loaded but idle.")
        case let m as SoftwareUpdateModule:
            add("Latest update check", m.output.isEmpty ? "No update scan collected. Use Check in the card to query Apple's update service." : m.output)
        case let m as ClipboardModule:
            add("History metadata", "History entries: \(m.items.count)\nPinned entries: \(m.pinned.count)\nHistory text size: \(bytes(UInt64(m.items.reduce(0) { $0 + $1.utf8.count })))\n\nText contents are omitted from this diagnostic report.")
        case let m as ClipboardInspectorModule:
            add("Clipboard sample", "Files found: \(m.files.count)\nImage present: \(m.image == nil ? "No" : "Yes")\n\(m.summary)\n\nClipboard file contents are not read by this view.")
            add("File metadata", listed(m.files.map { file in
                let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
                return "\(file.name)\n\(file.path)\n\((attributes?[.size] as? NSNumber).map { bytes($0.uint64Value) } ?? "Size unavailable")"
            }))
        case let m as ScratchpadModule: add("Document statistics", textStats(m.text) + "\nSave state: \(m.savedNote)")
        case let m as SnippetsModule:
            add("Snippet statistics", "Saved snippets: \(m.snippets.count)\nTotal characters: \(m.snippets.reduce(0) { $0 + $1.count })\nTotal UTF-8 bytes: \(m.snippets.reduce(0) { $0 + $1.utf8.count })\n\nSnippet contents are omitted from this report.")
        case let m as PasswordGeneratorModule:
            let pool = (m.useUpper ? 26 : 0) + (m.useLower ? 26 : 0) + (m.useDigits ? 10 : 0) + (m.useSymbols ? 13 : 0)
            add("Generation settings", "Requested length: \(Int(m.length))\nAlphabet size: \(pool)\nTheoretical entropy: \(pool > 0 ? String(format: "%.1f bits", m.length * log2(Double(pool))) : "Unavailable; no character sets enabled")\nGenerated length: \(m.password.count)\n\nEntropy assumes independent, uniform random choices from the configured alphabet. It describes these settings, not a strength assessment of an arbitrary password. Password contents are never included in this report.")
        case let m as JSONToolsModule:
            add("JSON input statistics", textStats(m.input))
            if let data = m.input.data(using: .utf8) {
                do {
                    let json = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                    func shape(_ value: Any, depth: Int = 0) -> (nodes: Int, depth: Int) {
                        guard depth < 100 else { return (1, depth) }
                        let children: [Any] = (value as? [String: Any]).map { Array($0.values) } ?? (value as? [Any]) ?? []
                        return children.reduce((1, depth)) { total, child in let s = shape(child, depth: depth + 1); return (total.0 + s.nodes, max(total.1, s.depth)) }
                    }
                    let s = shape(json)
                    add("JSON structure", "Valid JSON\nRoot: \(json is [String: Any] ? "object" : json is [Any] ? "array" : "scalar")\nValues / containers: \(s.nodes)\nNesting depth: \(s.depth)\nDepth scan capped at 100. Values are omitted from this report.")
                } catch { add("JSON validation", error.localizedDescription) }
            }
        case let m as EncodingToolsModule:
            add("Encoding statistics", textStats(m.input) + "\nBase64 output bytes: \(m.base64.utf8.count)\nHash algorithm: SHA-256\nRegex pattern length: \(m.regexPattern.count)\n\nInput and transformed contents are omitted.")
        case let m as ScreenshotOCRModule: add("OCR result statistics", textStats(m.ocrText) + "\nStatus: \(m.status)")
        case let m as QRCodeModule:
            add("QR input statistics", textStats(m.input) + "\nImage generated: \(m.image == nil ? "No" : "Yes")\nStatus: \(m.status)")
        case let m as ColorPickerModule: add("Selected color", "HEX: \(m.hex.isEmpty ? "Not picked" : m.hex)\nRGB: \(m.rgb.isEmpty ? "Not picked" : m.rgb)\n\(m.status)")
        case let m as ScreenshotModule: add("Capture state", "\(m.status)\nScreen recording access: \(CGPreflightScreenCaptureAccess() ? "Granted" : "Not granted / not determined")")
        case let m as UnitConverterModule:
            add("Conversion details", "Category: \(UnitConverterModule.categories[m.categoryIndex].name)\nInput: \(m.input)\nResult: \(m.result)\nUnits: \(m.unitNames.joined(separator: ", "))\nData conversion uses powers of 1024, despite the short KB / MB labels.")
        case let m as TimezonesModule:
            add("Time zones", listed(m.zones.map { id in
                guard let zone = TimeZone(identifier: id) else { return "\(id): invalid identifier" }
                let offset = zone.secondsFromGMT()
                return "\(id) · \(zone.abbreviation() ?? "") · UTC\(offset >= 0 ? "+" : "−")\(abs(offset) / 3600):\(String(format: "%02d", abs(offset) % 3600 / 60)) · DST \(zone.isDaylightSavingTime() ? "active" : "inactive")\nNext transition: \(zone.nextDaylightSavingTimeTransition?.formatted() ?? "None known")"
            }))
        case let m as PomodoroModule: add("Session statistics", "Timer: \(m.running ? "Running" : "Paused")\nConfigured duration: \(m.configuredSeconds) seconds\nRemaining: \(m.secondsLeft / 60)m \(m.secondsLeft % 60)s\nTask count: \(m.tasks.count)\n\nRemaining time uses ContinuousClock, includes sleep and catches up after delayed callbacks. Only the selected duration is persisted; active sessions are in memory.")
        case let m as KeepAwakeModule: add("Keep awake state", "\(m.isAwake ? "Enabled" : "Disabled")\n\(m.status)\nSystem sleep assertions below show the requesting process and assertion type.")
        case let m as QuickTogglesModule: add("Toggle snapshot", "Dark mode: \(m.darkMode ? "On" : "Off")\nKeep awake: \(m.keepingAwake ? "On" : "Off")")
        case let m as FocusModule: add("Focus sample", "Do Not Disturb: \(m.dnd)\nCamera: \(m.camera)\n\(m.status)\nThese checks are heuristic; they are not a complete privacy audit.")
        case let m as PrivacyMonitorModule: add("Connection sample", m.connections.isEmpty ? "No connection snapshot collected. Use Refresh in the card." : m.connections)
        case let m as CalendarModule:
            add("Calendar access and scope", "Authorization raw status: \(EKEventStore.authorizationStatus(for: .event).rawValue)\nEvents in current card: \(m.events.count)\nScope: next 24 hours\n\(m.status)\nEvent titles and meeting links are omitted from this report.")
        case let m as WindowManagerModule:
            add("Window access", "Accessibility access: \(AXIsProcessTrusted() ? "Granted" : "Not granted")\n\(m.status)\n\n\(NSScreen.screens.enumerated().map { index, screen in "Display \(index + 1): \(Int(screen.frame.width)) × \(Int(screen.frame.height)) points · scale \(screen.backingScaleFactor) · usable \(Int(screen.visibleFrame.width)) × \(Int(screen.visibleFrame.height)) points" }.joined(separator: "\n"))")
        case let m as MenuBarClockModule: add("Clock settings", "Format index: \(m.formatIndex)\nCurrent display: \(m.menuBarTitle)\nSystem zone: \(TimeZone.current.identifier)\nLocale: \(Locale.current.identifier)")
        case let m as ContextProfilesModule: add("Profile state", m.status.isEmpty ? "No profile action recorded in this session." : m.status)
        case let m as DeveloperToolsModule:
            add("Command context", "Working directory: \(m.workingDirectory)\nNo additional developer command is executed by this details view.")
            add("Command output", m.output.isEmpty ? "No developer command output collected." : m.output)
        case let m as PrivilegedOpsModule: add("Latest operation output", m.output.isEmpty ? "No privileged operation run. Probes below require no administrator elevation." : m.output)
        case let m as CleanerModule: add("Cleanup state", m.status.isEmpty ? "No purge operation run in this session." : m.status)
        case let m as SystemPowerModule: add("Power actions", m.status.isEmpty ? "No power action recorded. Current power settings are sampled below." : m.status)
        case is SettingsBackupModule:
            let state = AppState.shared
            add("Configuration snapshot", "Preset: \(state.preset?.title ?? "None")\nAvailable tools: \(state.allModules.count)\nEnabled tools: \(state.enabled.count)\nFavorites: \(state.favorites.count)\n\nEnabled IDs:\n\(state.enabled.sorted().joined(separator: "\n"))\n\nFavorites:\n\(state.favorites.sorted().joined(separator: "\n"))")
        default:
            add("Integration state", "\(module.info)\n\nThis tool currently provides a shortcut to a related app or setting. It does not implement a full manager. Available local inventory is shown below; unsupported monitoring is not represented as measured data.")
        }
        switch module.id {
        case "ssh.shortcuts":
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
            let config = try? String(contentsOf: url, encoding: .utf8)
            let aliases = config?.components(separatedBy: .newlines).filter { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("host ") } ?? []
            add("SSH aliases", listed(aliases) + "\nOnly Host declarations from ~/.ssh/config are listed. Includes are not expanded; key material is never read.")
        case "plugins":
            let shortcuts = AppState.shared.allCommands
            add("Registered commands", listed(shortcuts.map(\.title)) + "\nThere is currently no dynamic plugin registry in this app.")
        case "launcher":
            add("Running applications", listed(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { "\($0.localizedName ?? "App") · PID \($0.processIdentifier) · \($0.bundleIdentifier ?? "No bundle ID")" }.sorted()))
        case "automation":
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Services")
            let workflows = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasSuffix(".workflow") } ?? []
            add("User Quick Action workflows", listed(workflows) + "\nScope: ~/Library/Services. Shortcuts and system workflows are outside this inventory.")
        default: break
        }
        // Put measurements first and their scope / provenance after the data.
        if !sections.isEmpty { sections.append(sections.removeFirst()) }
        return sections
    }

    static func probes(_ module: any Module) -> [DetailProbe] {
        func p(_ title: String, _ exe: String, _ args: [String] = [], _ timeout: TimeInterval = 8) -> DetailProbe { DetailProbe(title: title, executable: exe, arguments: args, timeout: timeout) }
        func cli(_ name: String) -> String {
            ["/opt/homebrew/bin/", "/usr/local/bin/", "/usr/bin/", "/bin/"].map { $0 + name }.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/\(name)"
        }
        switch module.id {
        case "system.stats", "cleaner", "system.privileged":
            return [p("Virtual memory page counts", "/usr/bin/vm_stat"), p("Swap usage", "/usr/sbin/sysctl", ["vm.swapusage"]), p("Memory pressure query", "/usr/bin/memory_pressure", ["-Q"]), p("Load average and uptime", "/usr/bin/uptime")]
        case "disk.usage": return [p("System volume and APFS", "/usr/sbin/diskutil", ["info", "/"]), p("Mounted filesystem capacity", "/bin/df", ["-h"]), p("Disk I/O samples", "/usr/sbin/iostat", ["-d", "-c", "2", "-w", "1"])]
        case "battery.power": return [p("Battery and power source", "/usr/bin/pmset", ["-g", "batt"]), p("Detailed battery registry", "/usr/sbin/ioreg", ["-r", "-c", "AppleSmartBattery"]), p("Power settings", "/usr/bin/pmset", ["-g", "custom"])]
        case "network.info": return [p("Active network paths", "/usr/sbin/scutil", ["--nwi"]), p("DNS configuration", "/usr/sbin/scutil", ["--dns"]), p("Default IPv4 route", "/sbin/route", ["-n", "get", "default"]), p("Interface counters", "/usr/sbin/netstat", ["-ib"])]
        case "dev.ports", "privacy.monitor": return [p("TCP and UDP sockets", "/usr/sbin/lsof", ["-nP", "-iTCP", "-iUDP"], 12)]
        case "dev.docker": return [p("Container resource samples", cli("docker"), ["stats", "--no-stream", "--all", "--format", "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}\t{{.BlockIO}}\t{{.PIDs}}"], 12), p("Container image / state / ports", cli("docker"), ["ps", "-a", "--format", "table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"]), p("Docker storage inventory", cli("docker"), ["system", "df"], 12)]
        case "dev.brew": return [p("Installed formula versions", cli("brew"), ["list", "--versions"], 12), p("Background services", cli("brew"), ["services", "list"], 12)]
        case "agents.manager", "startup.largefiles": return [p("Loaded user launch jobs", "/bin/launchctl", ["list"]), p("Disabled user jobs", "/bin/launchctl", ["print-disabled", "gui/\(getuid())"])]
        case "system.awake", "quick.toggles", "system.focus", "context.profiles": return [p("Sleep and activity assertions", "/usr/bin/pmset", ["-g", "assertions"])]
        case "system.power": return [p("Power configuration", "/usr/bin/pmset", ["-g", "custom"]), p("Scheduled wake / sleep events", "/usr/bin/pmset", ["-g", "sched"])]
        case "sw.update": return [p("Installed macOS version", "/usr/bin/sw_vers"), p("Recent software installation history", "/usr/sbin/softwareupdate", ["--history"], 10)]
        case "version.switcher": return [p("Node executable version", cli("node"), ["--version"]), p("Python executable version", cli("python3"), ["--version"]), p("Installed Java runtimes", "/usr/libexec/java_home", ["-V"]), p("Selected developer directory", "/usr/bin/xcode-select", ["-p"])]
        case "apps.uninstall": return [p("Process resource inventory", "/bin/ps", ["-axo", "pid,ppid,pcpu,rss,etime,comm", "-r"])]
        case "menu.hider": return [p("Menu bar auto-hide preference", "/usr/bin/defaults", ["read", "NSGlobalDomain", "_HIHideMenuBar"])]
        default: return []
        }
    }
}

struct ToolDetailsView: View {
    let module: any Module
    @StateObject private var model = ToolDetailsModel()
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(module.title + " details", systemImage: module.symbol).font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                if let date = model.sampledAt { Text("Sample started \(date.formatted(date: .abbreviated, time: .standard))").font(.caption).foregroundStyle(.secondary) }
                if model.loading { ProgressView().controlSize(.small) }
                Spacer()
                Button(copied ? "Copied" : "Copy report") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(module.title + "\n" + model.report, forType: .string)
                    copied = true
                }.disabled(model.loading)
                Button("Refresh details") { copied = false; model.refresh(module) }.disabled(model.loading)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(model.sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.title).font(.system(size: 12, weight: .semibold))
                            Text(section.text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(12).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(18).frame(minWidth: 650, idealWidth: 740, minHeight: 500, idealHeight: 680)
            .task { model.refresh(module) }.onDisappear { model.cancel() }
    }
}
