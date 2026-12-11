import AppKit
import Foundation
import SwiftUI

struct BrowserTabItem: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let browser: String
    let windowID: Int
    let tabIndex: Int
    let nativeID: Int?
    let title: String
    let url: String
    var domain: String { URL(string: url)?.host ?? "Internal / local page" }
}

extension BrowserTabItem {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) throws -> Int {
            if let n = try? values.decode(Int.self, forKey: key) { return n }
            let text = try values.decode(String.self, forKey: key)
            guard let n = Int(text) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: values, debugDescription: "Invalid browser identifier")
            }
            return n
        }
        id = try values.decode(String.self, forKey: .id)
        browser = try values.decode(String.self, forKey: .browser)
        windowID = try number(.windowID)
        tabIndex = try number(.tabIndex)
        if !values.contains(.nativeID) { nativeID = nil }
        else if try values.decodeNil(forKey: .nativeID) { nativeID = nil }
        else { nativeID = try number(.nativeID) }
        title = try values.decode(String.self, forKey: .title)
        url = try values.decode(String.self, forKey: .url)
    }
}

struct BrowserProcess: Identifiable, Sendable {
    let id: Int32
    let parent: Int32
    let browser: String?
    let name: String
    let role: String
    let bytes: UInt64
    let cpu: Double
}

struct TabHeap: Sendable {
    let used: Double
    let allocated: Double
    let nodes: Int?
    let documents: Int?
    let listeners: Int?
}

@MainActor
final class BrowserTabsModule: Module, ObservableObject {
    let id = "browser.tabs"
    let title = "Browser Tabs"
    let symbol = "globe"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }
    @Published var tabs: [BrowserTabItem] = []
    @Published var processes: [BrowserProcess] = []
    @Published var heaps: [String: TabHeap] = [:]
    @Published var status = "Refresh to read browser tabs and process RAM."
    @Published var heapStatus = ""
    @Published var refreshing = false
    @Published var sampledAt: Date?
    @Published var query = ""
    @Published var connectHeap = false
    @Published var chromePort = "9222"
    @Published var bravePort = "9223"
    @Published var readBrowserLabels = false
    @Published var reportedMemory: [String: BrowserReportedMemory] = [:]
    @Published var memoryLabelStatus = ""
    private var refreshTask: Task<Void, Never>?

    var view: AnyView { AnyView(BrowserTabsView(module: self)) }
    func commands() -> [Command] { [Command(title: "Refresh browser memory", keywords: ["tabs", "ram", "browser"]) { [weak self] in self?.refresh() }] }

    var autoRefreshInterval: TimeInterval? { 25 }
    func autoRefreshTick() { refresh() }

    func start() {}
    func stop() { refreshTask?.cancel(); refreshTask = nil; refreshing = false }
    var browserMemoryMB: [String: Int] {
        Dictionary(grouping: processes.compactMap { p in p.browser.map { ($0, p.bytes) } }, by: { $0.0 })
            .mapValues { Int($0.reduce(UInt64(0)) { $0 + $1.1 } / 1_048_576) }
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        status = "Reading tabs and process memory…"
        heaps = [:]
        heapStatus = ""
        reportedMemory = [:]; memoryLabelStatus = ""
        let names = Set(NSWorkspace.shared.runningApplications.compactMap(\.localizedName))
        let ports = connectHeap ? ["chrome": Int(chromePort) ?? 0, "brave": Int(bravePort) ?? 0] : [:]
        let readLabels = readBrowserLabels
        let browserPIDs = Dictionary(NSWorkspace.shared.runningApplications.compactMap { app -> (String, Int32)? in
            guard let key = ["com.google.Chrome": "chrome", "com.brave.Browser": "brave"][app.bundleIdentifier ?? ""] else { return nil }
            return (key, app.processIdentifier)
        }, uniquingKeysWith: { first, _ in first })
        refreshTask = Task { [weak self] in
            let result = await Task.detached { Self.collect(runningNames: names) }.value
            guard !Task.isCancelled, let self else { return }
            self.tabs = result.tabs
            self.processes = result.processes
            self.sampledAt = Date()
            self.status = result.errors.isEmpty ? "\(result.tabs.count) tabs · \(result.processes.filter { $0.browser != nil }.count) browser processes" : result.errors.joined(separator: "\n")
            if readLabels {
                let memory = await Task.detached(priority: .utility) { BrowserTabMemoryReader.read(tabs: result.tabs, pids: browserPIDs) }.value
                guard !Task.isCancelled else { return }
                self.reportedMemory = memory.readings; self.memoryLabelStatus = memory.message
            }
            if !ports.isEmpty {
                self.heapStatus = "Reading connected Chromium page heaps…"
                let readings = await BrowserHeapReader.read(tabs: result.tabs, ports: ports)
                guard !Task.isCancelled else { return }
                self.heaps = readings.heaps
                self.heapStatus = readings.messages.joined(separator: "\n")
            }
            self.refreshing = false
        }
    }

    private nonisolated static func collect(runningNames: Set<String>) -> (tabs: [BrowserTabItem], processes: [BrowserProcess], errors: [String]) {
        var tabs: [BrowserTabItem] = []
        var errors: [String] = []
        for (key, name) in [("chrome", "Google Chrome"), ("brave", "Brave Browser"), ("safari", "Safari")] where runningNames.contains(name) {
            // JSON preserves Unicode, tabs and newlines in page titles and URLs.
            let script = """
            var app = Application('\(name)');
            var result = [];
            var windows = app.windows();
            for (var wi = 0; wi < windows.length; wi++) {
                var w = windows[wi], ts = w.tabs(), wid = Number(w.id());
                for (var ti = 0; ti < ts.length; ti++) {
                    var t = ts[ti], nativeID = null;
                    \(key == "safari" ? "" : "nativeID = Number(t.id());")
                    result.push({id: '\(key)-' + wid + '-' + (nativeID === null ? ti + 1 : nativeID), browser: '\(key)', windowID: wid, tabIndex: ti + 1, nativeID: nativeID, title: \(key == "safari" ? "t.name()" : "t.title()") || '', url: t.url() || ''});
                }
            }
            JSON.stringify(result);
            """
            let out = DiagnosticCommand.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", script], timeout: 12)
            if out.succeeded {
                do { tabs += try JSONDecoder().decode([BrowserTabItem].self, from: Data(out.output.utf8)) }
                catch { errors.append("\(name): could not decode tab data. \(error.localizedDescription)") }
            } else {
                errors.append("\(name): \(out.output.isEmpty ? "Tab access unavailable. Check Automation permission." : String(out.output.prefix(350)))")
            }
        }
        let ps = DiagnosticCommand.run("/bin/ps", ["-axo", "pid=,ppid=,rss=,pcpu=,comm="])
        if !ps.succeeded { errors.append("Process readings unavailable: \(ps.output)") }
        return (tabs, parseProcesses(ps.output), errors)
    }

    nonisolated static func parseProcesses(_ raw: String) -> [BrowserProcess] {
        struct Row { let pid: Int32; let parent: Int32; let bytes: UInt64; let cpu: Double; let path: String }
        let rows: [Row] = raw.split(separator: "\n").compactMap { line in
            let p = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard p.count >= 5, let pid = Int32(p[0]), let parent = Int32(p[1]), let kb = UInt64(p[2]), let cpu = Double(p[3]) else { return nil }
            return Row(pid: pid, parent: parent, bytes: kb * 1024, cpu: cpu, path: p.dropFirst(4).joined(separator: " "))
        }
        var owners: [Int32: String] = [:]
        for r in rows {
            if r.path.contains("/Google Chrome.app/Contents/") { owners[r.pid] = "chrome" }
            else if r.path.contains("/Brave Browser.app/Contents/") { owners[r.pid] = "brave" }
            else if r.path.contains("/Safari.app/Contents/") { owners[r.pid] = "safari" }
        }
        // Attribute descendants only when ownership is supported by the process tree.
        for _ in 0..<8 {
            var changed = false
            for r in rows where owners[r.pid] == nil {
                if let owner = owners[r.parent] { owners[r.pid] = owner; changed = true }
            }
            if !changed { break }
        }
        return rows.compactMap { r in
            let webkit = r.path.contains("com.apple.WebKit")
            guard owners[r.pid] != nil || webkit else { return nil }
            let lower = r.path.lowercased()
            let role = lower.contains("renderer") || lower.contains("webcontent") ? "Web content" :
                lower.contains("gpu") ? "GPU" : lower.contains("network") ? "Network" : lower.contains("helper") ? "Helper" : "Browser / service"
            return BrowserProcess(id: r.pid, parent: r.parent, browser: owners[r.pid], name: (r.path as NSString).lastPathComponent, role: role, bytes: r.bytes, cpu: r.cpu)
        }.sorted { $0.bytes > $1.bytes }
    }

    func closeTab(_ tab: BrowserTabItem) {
        guard !refreshing else { return }
        if tab.nativeID == nil, tabs.filter({ $0.browser == tab.browser && $0.windowID == tab.windowID && $0.url == tab.url }).count > 1 {
            status = "Safari has duplicate URLs in this window. Close the desired tab in Safari to avoid closing the wrong duplicate."
            return
        }
        refreshing = true
        let app = Self.browserName(tab.browser)
        let script = """
        var app = Application('\(app)');
        if (!app.running()) throw Error('Browser has stopped. Refresh first.');
        var w = app.windows.byId(\(tab.windowID));
        var t = \(tab.nativeID.map { "w.tabs.byId(\($0))" } ?? "w.tabs[\(tab.tabIndex - 1)]");
        if (t.url() !== \(Self.jsonString(tab.url))) throw Error('Tab changed. Refresh before closing.');
        t.close();
        """
        refreshTask = Task { [weak self] in
            let out = await Task.detached { DiagnosticCommand.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", script]) }.value
            guard !Task.isCancelled, let self else { return }
            self.refreshing = false
            if out.succeeded { self.refresh() } else { self.status = out.output }
        }
    }
    nonisolated private static func jsonString(_ value: String) -> String {
        String(decoding: try! JSONEncoder().encode(value), as: UTF8.self)
    }
    nonisolated static func browserName(_ key: String) -> String {
        switch key { case "chrome": return "Google Chrome"; case "brave": return "Brave Browser"; default: return "Safari" }
    }
}

struct BrowserTabsView: View {
    @ObservedObject var module: BrowserTabsModule
    @State private var showProcesses = false
    @State private var heapFirst = false
    @State private var memoryFirst = false
    private func bytes(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .memory) }
    private var filtered: [BrowserTabItem] {
        let list = module.tabs.filter { module.query.isEmpty || ($0.title + " " + $0.url).localizedCaseInsensitiveContains(module.query) }
        if memoryFirst { return list.sorted { (module.reportedMemory[$0.id]?.bytes ?? 0) > (module.reportedMemory[$1.id]?.bytes ?? 0) } }
        return heapFirst ? list.sorted { (module.heaps[$0.id]?.used ?? -1) > (module.heaps[$1.id]?.used ?? -1) } : list
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(module.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer()
                Button(module.refreshing ? "Reading…" : "Refresh") { module.refresh() }.disabled(module.refreshing)
            }
            if let time = module.sampledAt { Text("Sampled \(time.formatted(date: .omitted, time: .standard))").font(.caption2).foregroundStyle(.secondary) }
            TextField("Search tab title, URL or domain", text: $module.query).textFieldStyle(.roundedBorder)
            ForEach(["chrome", "brave", "safari"], id: \.self) { key in
                let tabs = module.tabs.filter { $0.browser == key }
                let procs = module.processes.filter { $0.browser == key }
                if !tabs.isEmpty || !procs.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(BrowserTabsModule.browserName(key)).font(.system(size: 12, weight: .semibold))
                        Text("\(bytes(procs.reduce(0) { $0 + $1.bytes })) RSS · \(String(format: "%.1f", procs.reduce(0) { $0 + $1.cpu }))% CPU · \(procs.count) processes")
                            .font(.caption).foregroundStyle(.orange)
                        Text("\(tabs.count) tabs · \(Set(tabs.map(\.windowID)).count) windows · \(Set(tabs.map(\.domain)).count) domains · \(tabs.count - Set(tabs.map(\.url)).count) duplicate URLs")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Text("Process RAM (RSS) includes overhead and can count shared pages twice. Tabs can share processes; browser-reported tab readings below use a separate source and should not be summed with RSS.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            let unassigned = module.processes.filter { $0.browser == nil }
            if !unassigned.isEmpty {
                Text("Other / unassigned WebKit: \(bytes(unassigned.reduce(0) { $0 + $1.bytes })) across \(unassigned.count) processes. Excluded from Safari; these may belong to other apps.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            DisclosureGroup("Per-tab heap connection (Chrome / Brave)") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Read page metrics from an existing local debugging session", isOn: $module.connectHeap)
                    FlowLayout {
                        Text("Chrome port"); TextField("9222", text: $module.chromePort).frame(width: 60)
                        Text("Brave port"); TextField("9223", text: $module.bravePort).frame(width: 60)
                    }
                    Text("Enable this only for a browser already configured for local debugging with a dedicated profile, then Refresh. No browser settings are changed. JS heap covers the page's V8 isolate, which may be shared; it excludes much of total RAM. Safari and ambiguous duplicate URLs show unavailable.")
                        .font(.caption2).foregroundStyle(.secondary)
                    if !module.heapStatus.isEmpty { Text(module.heapStatus).font(.caption2).textSelection(.enabled) }
                }.padding(.top, 6)
            }.font(.caption)
            Toggle("Read browser-displayed tab memory (Accessibility)", isOn: $module.readBrowserLabels).font(.caption).disabled(module.refreshing)
            if !module.memoryLabelStatus.isEmpty {
                Text(module.memoryLabelStatus).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Largest browser-reported tab memory first", isOn: $memoryFirst).font(.caption).disabled(module.reportedMemory.isEmpty)
            Toggle("Largest measured JS heap first", isOn: $heapFirst).font(.caption).disabled(module.heaps.isEmpty)
            processBreakdown
            ForEach(filtered) { tab in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(tab.title.isEmpty ? "Untitled tab" : tab.title).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Close") { module.closeTab(tab) }.disabled(module.refreshing).controlSize(.small)
                    }
                    Text(tab.url).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text("\(BrowserTabsModule.browserName(tab.browser)) · Window \(windowNumber(tab)) · Tab \(tab.tabIndex) · \(tab.domain)").font(.caption2).foregroundStyle(.secondary)
                    if let memory = module.reportedMemory[tab.id] {
                        Text("Browser-reported tab memory: \(memory.displayedValue) · may be cached")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if let heap = module.heaps[tab.id] {
                        Text("JS heap: \(bytes(UInt64(max(0, heap.used)))) used / \(bytes(UInt64(max(0, heap.allocated)))) allocated").font(.caption).foregroundStyle(.orange)
                        if let nodes = heap.nodes { Text("\(nodes) DOM nodes · \(heap.documents ?? 0) documents · \(heap.listeners ?? 0) event listeners").font(.caption2).foregroundStyle(.secondary) }
                    } else if module.reportedMemory[tab.id] == nil {
                        Text("Per-tab RAM unavailable\(module.connectHeap ? " · JS heap not measured" : " · connect a debugging session for JS heap")").font(.caption2).foregroundStyle(.secondary)
                    }
                }.padding(9).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
            if filtered.isEmpty { Text(module.tabs.isEmpty ? "No tabs discovered. Refresh to check running browsers and permissions." : "No matching tabs.").font(.caption).foregroundStyle(.secondary) }

        }.buttonStyle(.bordered).controlSize(.small)
    }
    private func windowNumber(_ tab: BrowserTabItem) -> Int {
        let windows = Set(module.tabs.filter { $0.browser == tab.browser }.map(\.windowID)).sorted()
        return (windows.firstIndex(of: tab.windowID) ?? 0) + 1
    }
    private var processBreakdown: some View {
            DisclosureGroup("Process memory breakdown", isExpanded: $showProcesses) {
                ForEach(module.processes) { p in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading) {
                            Text(p.name).fixedSize(horizontal: false, vertical: true)
                            Text("PID \(p.id) · \(p.role) · \(p.browser.map(BrowserTabsModule.browserName) ?? "Unassigned WebKit")").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(bytes(p.bytes))\n\(String(format: "%.1f", p.cpu))% CPU").multilineTextAlignment(.trailing).monospacedDigit()
                    }.font(.caption2).padding(.vertical, 3)
                }
            }.font(.caption)
    }

}
