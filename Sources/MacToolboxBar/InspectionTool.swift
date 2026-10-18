import AppKit
import Foundation
import SwiftUI

struct InspectionSection: Identifiable, Sendable, Codable {
    let title: String
    let text: String
    var expanded = false
    var id: String { title }
}
struct InspectionReport: Sendable, Codable {
    var summary: String
    var sections: [InspectionSection] = []
    var warnings: [String] = []
    mutating func add(_ title: String, _ text: String, expanded: Bool = false) {
        sections.append(InspectionSection(title: title, text: text, expanded: expanded))
    }
    var text: String {
        ([summary] + warnings.map { "Notice: " + $0 } + sections.map { "\($0.title)\n\($0.text)" }).joined(separator: "\n\n")
    }
    @discardableResult
    mutating func probe(_ title: String, _ executable: String, _ args: [String] = [], timeout: TimeInterval = 8) -> DiagnosticResult {
        let result = DiagnosticCommand.run(executable, args, timeout: timeout)
        add(title, "Source: \(([executable] + args).joined(separator: " "))\n\n\(result.output.isEmpty ? (result.succeeded ? "Completed successfully." : "No output.") : result.output)")
        if !result.succeeded { warnings.append("\(title): \(result.timedOut ? "timed out; results may be incomplete" : "unavailable (exit \(result.exitCode))").") }
        return result
    }
}
struct InspectionRequest: Sendable, Codable, Equatable {
    var path = ""
    var option = ""
    var action = "inspect"
    var includeInactive = false
}

@MainActor
class InspectionModule: Module, ObservableObject {
    let id: String
    let title: String
    let symbol: String
    let info: String
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    let pathPrompt: String?
    let optionPrompt: String?
    let allowsFiles: Bool
    var showsInactiveToggle = false
    var actions: [(id: String, title: String)] = [("inspect", "Inspect")]
    @Published var inputPath = "" { didSet { UserDefaults.standard.set(inputPath, forKey: id + ".inspection.path") } }
    @Published var option = "" { didSet { UserDefaults.standard.set(option, forKey: id + ".inspection.option") } }
    @Published var includeInactive = false
    @Published var report: InspectionReport?
    @Published var running = false
    @Published var sampledAt: Date?
    @Published var status = "No inspection yet."
    @Published var history: [InspectionHistoryEntry] = []
    @Published var archiveNotice = ""
    private var archiveGeneration = 0
    @Published var rememberReports = false {
        didSet {
            UserDefaults.standard.set(rememberReports, forKey: id + ".inspection.remember")
            persistHistory()
        }
    }
    private let collect: @Sendable (InspectionRequest) -> InspectionReport
    private var task: Task<Void, Never>?
    private var worker: Task<InspectionReport, Never>?
    private var generation = 0

    init(id: String, title: String, symbol: String, info: String, pathPrompt: String? = nil,
         allowsFiles: Bool = false, optionPrompt: String? = nil,
         collect: @escaping @Sendable (InspectionRequest) -> InspectionReport) {
        self.id = id; self.title = title; self.symbol = symbol; self.info = info
        self.pathPrompt = pathPrompt; self.allowsFiles = allowsFiles; self.optionPrompt = optionPrompt; self.collect = collect
        inputPath = UserDefaults.standard.string(forKey: id + ".inspection.path") ?? ""
        option = UserDefaults.standard.string(forKey: id + ".inspection.option") ?? ""
        rememberReports = UserDefaults.standard.bool(forKey: id + ".inspection.remember")
        if rememberReports { history = InspectionArchive.load(id: id) }
    }
    var view: AnyView { AnyView(InspectionToolView(module: self)) }
    func start() {}
    func cancelInspection() { generation += 1; task?.cancel(); worker?.cancel(); running = false }
    func stop() { cancelInspection() }
    func commands() -> [Command] { [] }
    func inspect(_ action: String = "inspect") {
        cancelInspection()
        let token = generation
        let request = InspectionRequest(path: (inputPath as NSString).expandingTildeInPath, option: option, action: action, includeInactive: includeInactive)
        let collector = collect
        running = true
        status = "Inspecting…"
        report = nil
        sampledAt = nil
        let worker = Task.detached(priority: .utility) { collector(request) }
        self.worker = worker
        task = Task { [weak self] in
            let result = await worker.value
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.report = result
            self.sampledAt = Date()
            self.status = result.warnings.isEmpty ? "Inspection complete." : "Inspection complete with \(result.warnings.count) notice(s)."
            self.running = false
            let entry = InspectionHistoryEntry(id: UUID(), date: self.sampledAt!, request: request, report: result)
            self.history.insert(entry, at: 0)
            self.history = InspectionArchive.bounded(self.history)
            self.persistHistory()
        }
    }
    func choosePath() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = allowsFiles
        panel.allowsMultipleSelection = false
        panel.prompt = "Inspect"
        if panel.runModal() == .OK, let url = panel.url { inputPath = url.path }
    }
    func copyReport() {
        guard let report else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(title)\nSampled: \(sampledAt?.formatted() ?? "Unknown")\n\n\(report.text)", forType: .string)
    }
    private func persistHistory() {
        archiveGeneration += 1
        let generation = archiveGeneration
        InspectionArchive.enqueue(id: id, entries: rememberReports ? history : nil) { [weak self] error in
            Task { @MainActor in
                guard let self, generation == self.archiveGeneration else { return }
                self.archiveNotice = error.map { "Report history could not be saved / cleared: " + $0 } ?? ""
            }
        }
    }
    func clearHistory() { history = []; persistHistory() }
    func saveReport() {
        guard let report else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = id + "-report.txt"
        if panel.runModal() == .OK, let url = panel.url {
            do { try "\(title)\nSampled: \(sampledAt?.formatted() ?? "Unknown")\n\n\(report.text)".write(to: url, atomically: true, encoding: .utf8) }
            catch { status = "Could not save report: \(error.localizedDescription)" }
        }
    }
    var latestComparison: String? {
        guard let latest = history.first,
              let previous = history.dropFirst().first(where: { $0.request.path == latest.request.path && $0.request.option == latest.request.option && $0.request.includeInactive == latest.request.includeInactive && $0.request.action == latest.request.action }) else { return nil }
        return "Compared with \(previous.date.formatted())\n\n" + InspectionArchive.comparison(previous.report, latest.report)
    }
}

struct InspectionToolView: View {
    @ObservedObject var module: InspectionModule
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let prompt = module.pathPrompt {
                Text(prompt).font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("Folder or file path", text: $module.inputPath).textFieldStyle(.roundedBorder)
                    Button("Choose…") { module.choosePath() }.fixedSize()
                }.disabled(module.running)
            }
            if let prompt = module.optionPrompt {
                TextField(prompt, text: $module.option).textFieldStyle(.roundedBorder).disabled(module.running)
            }
            if module.showsInactiveToggle {
                Toggle("Include inactive audio clients", isOn: $module.includeInactive).font(.caption).disabled(module.running)
            }
            FlowLayout {
                ForEach(module.actions, id: \.id) { action in
                    Button(action.title) { module.inspect(action.id) }.disabled(module.running)
                }
                if module.running { Button("Cancel") { module.cancelInspection(); module.status = "Cancelled." } }
                Button("Copy report") { module.copyReport() }.disabled(module.report == nil || module.running)
                Button("Save report…") { module.saveReport() }.disabled(module.report == nil || module.running)
            }.buttonStyle(.bordered).controlSize(.small)
            HStack {
                if module.running { ProgressView().controlSize(.small) }
                Text(module.status).font(.caption).foregroundStyle(.secondary)
            }
            if let date = module.sampledAt { Text("Sampled \(date.formatted(date: .abbreviated, time: .standard))").font(.caption2).foregroundStyle(.secondary) }
            if let report = module.report {
                Text(report.summary).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                ForEach(report.sections) { section in InspectionSectionView(section: section) }
            }
            DisclosureGroup("Report history (\(module.history.count))") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Remember reports on this Mac", isOn: $module.rememberReports)
                    if !module.archiveNotice.isEmpty { Text(module.archiveNotice).foregroundStyle(.orange) }
                    Text("Keeps up to 10 reports, limited to 2 MB per tool. Reports can contain local paths and system details. Saved paths and options are remembered separately.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let comparison = module.latestComparison {
                        DisclosureGroup("Changes since previous matching inspection") {
                            Text(comparison).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    ForEach(module.history) { entry in
                        DisclosureGroup(entry.date.formatted() + " · " + entry.report.summary) {
                            Text(entry.report.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button("Clear report history") { module.clearHistory() }.disabled(module.history.isEmpty)
                }.font(.caption).padding(.top, 5)
            }.font(.caption)
        }
    }
}
private struct InspectionSectionView: View {
    let section: InspectionSection
    @State private var expanded: Bool
    init(section: InspectionSection) { self.section = section; _expanded = State(initialValue: section.expanded) }
    var body: some View {
        DisclosureGroup(section.title, isExpanded: $expanded) {
            Text(section.text).font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
        }.font(.caption)
    }
}

enum InspectionSupport {
    static func bytes(_ value: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory) }
    static func canonical(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path }
    static func contains(_ path: String, root: String) -> Bool { path == root || path.hasPrefix(root == "/" ? "/" : root + "/") }
    static func directory(_ path: String) -> String? {
        guard !path.isEmpty else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return canonical(path)
    }
    static func plist(_ text: String) -> [String: Any]? {
        guard let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>", range: start.lowerBound..<text.endIndex),
              let data = String(text[start.lowerBound..<end.upperBound]).data(using: .utf8) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
    static func storageDirectory() throws -> URL {
        let url = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("MacToolboxBar/Inspections", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func allocatedSize(_ path: String, timeout: TimeInterval = 4) -> (UInt64?, String?) {
        let r = DiagnosticCommand.run("/usr/bin/du", ["-sk", path], timeout: timeout)
        guard r.succeeded, let first = r.output.split(whereSeparator: \.isWhitespace).first, let kb = UInt64(first) else {
            return (nil, r.timedOut ? "Scan timed out" : String(r.output.prefix(250)))
        }
        return (kb * 1024, nil)
    }
}
