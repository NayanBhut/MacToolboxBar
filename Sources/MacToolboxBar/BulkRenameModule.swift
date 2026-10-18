import AppKit
import Darwin
import Foundation
import SwiftUI

struct RenameOptions: Sendable {
    var find = ""
    var replacement = ""
    var prefix = ""
    var suffix = ""
    var number = false
    var preserveExtension = true
}
struct RenameCandidate: Identifiable, Sendable {
    let source: String
    let destination: String
    let stamp: FileStamp?
    var problem: String?
    var id: String { source }
    var changed: Bool { source != destination }
}
struct RenameChange: Sendable {
    let source: String
    let destination: String
    let stamp: FileStamp
}
struct RenameOutcome: Sendable {
    let outstanding: [RenameChange]
    let message: String
    var preservePreviousUndo = false
}
enum BulkRenameEngine {
    static func exists(_ path: String) -> Bool { var value = stat(); return lstat(path, &value) == 0 || errno != ENOENT }
    static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased(with: Locale(identifier: "en_US_POSIX")) }
    static func plan(_ paths: [String], options: RenameOptions) -> [RenameCandidate] {
        var seen: Set<String> = []
        var rows = paths.filter { seen.insert($0).inserted }.sorted().enumerated().map { index, path in
            let url = URL(fileURLWithPath: path)
            let name = url.lastPathComponent
            let ext = options.preserveExtension ? (name as NSString).pathExtension : ""
            let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
            let replaced = options.find.isEmpty ? base : base.replacingOccurrences(of: options.find, with: options.replacement)
            let newName = options.prefix + (options.number ? String(format: "%03d_", index + 1) : "") + replaced + options.suffix + (ext.isEmpty ? "" : "." + ext)
            let destination = url.deletingLastPathComponent().appendingPathComponent(newName).path
            let stamp = try? FileStamp.read(path)
            var problem: String?
            if stamp == nil { problem = "Not an accessible regular file." }
            if newName.isEmpty || newName == "." || newName == ".." || newName.utf8.count > 255 ||
                newName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0 == "/" || $0 == ":" }) {
                problem = "Invalid filename (control characters, slash, colon, empty name or over 255 bytes)."
            }
            if path != destination, exists(destination) { problem = "Destination already exists, including a case-only name match." }
            if path != destination, key(path) == key(destination) { problem = "Case-only renames are not supported in this tool." }
            return RenameCandidate(source: path, destination: destination, stamp: stamp, problem: problem)
        }
        let destinations = Dictionary(grouping: rows.filter(\.changed), by: { key($0.destination) })
        for index in rows.indices where rows[index].changed && (destinations[key(rows[index].destination)]?.count ?? 0) > 1 {
            rows[index].problem = "Multiple files have the same destination name."
        }
        return rows
    }
    static func move(_ source: String, _ destination: String, expected: FileStamp) throws {
        guard try FileStamp.read(source) == expected else { throw FileToolError("Source changed: " + source) }
        guard renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 else {
            throw FileToolError("Could not rename \((source as NSString).lastPathComponent): \(String(cString: strerror(errno)))")
        }
    }
    static func apply(_ plan: [RenameCandidate]) -> RenameOutcome {
        let changes = plan.filter(\.changed)
        guard !changes.isEmpty, changes.allSatisfy({ $0.problem == nil && $0.stamp != nil }) else {
            return RenameOutcome(outstanding: [], message: "Preview has conflicts or no changes. Nothing renamed.", preservePreviousUndo: true)
        }
        for row in changes {
            guard let stamp = row.stamp, (try? FileStamp.read(row.source)) == stamp, !exists(row.destination) else {
                return RenameOutcome(outstanding: [], message: "A file or destination changed since the preview. Preview again. Nothing renamed.", preservePreviousUndo: true)
            }
        }
        var completed: [RenameChange] = []
        do {
            for row in changes {
                guard let stamp = row.stamp else { continue }
                try move(row.source, row.destination, expected: stamp)
                completed.append(RenameChange(source: row.source, destination: row.destination, stamp: stamp))
            }
            return RenameOutcome(outstanding: completed, message: "Renamed \(completed.count) file(s). Undo is available for this session.")
        } catch {
            let restored = undo(completed)
            return RenameOutcome(outstanding: restored.outstanding, message: error.localizedDescription + "\n" + restored.message, preservePreviousUndo: restored.outstanding.isEmpty)
        }
    }
    static func undo(_ changes: [RenameChange]) -> RenameOutcome {
        var remaining: [RenameChange] = []; var errors: [String] = []
        for change in changes.reversed() {
            do { try move(change.destination, change.source, expected: change.stamp) }
            catch { remaining.append(change); errors.append(error.localizedDescription) }
        }
        return RenameOutcome(outstanding: remaining.reversed(), message: errors.isEmpty ? "Restored original names." : "Some names could not be restored.\n" + errors.joined(separator: "\n"))
    }
}
@MainActor final class BulkRenameModule: Module, ObservableObject {
    let id = "tools.bulkrename"
    let title = "Bulk Rename"
    let symbol = "pencil.and.list.clipboard"
    let info = "Preview and undo literal filename replacements, prefixes, suffixes and numbering, inspired by PowerRename. Regular files only; existing names are never overwritten."
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var paths: [String] = [] { didSet { invalidate() } }
    @Published var find = "" { didSet { invalidate() } }
    @Published var replacement = "" { didSet { invalidate() } }
    @Published var prefix = "" { didSet { invalidate() } }
    @Published var suffix = "" { didSet { invalidate() } }
    @Published var number = false { didSet { invalidate() } }
    @Published var preserveExtension = true { didSet { invalidate() } }
    @Published var mutating = false
    @Published var undoChanges: [RenameChange] = []
    @Published var operationStatus = ""
    let job = ToolJob<[RenameCandidate]>()
    private var mutationTask: Task<Void, Never>?
    var view: AnyView { AnyView(BulkRenameView(module: self, job: job)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() { if !mutating { job.cancel() } }
    private func invalidate() { job.cancel(); job.result = nil }
    func choose() {
        let selected = FileToolSupport.choose(multiple: true)
        guard !selected.isEmpty else { return }
        guard selected.count <= 100 else { operationStatus = "Choose up to 100 files per batch."; return }
        paths = selected; operationStatus = ""
    }
    func preview() {
        let paths = paths
        let options = RenameOptions(find: find, replacement: replacement, prefix: prefix, suffix: suffix, number: number, preserveExtension: preserveExtension)
        operationStatus = ""
        job.run { BulkRenameEngine.plan(paths, options: options) }
    }
    func apply() {
        guard !mutating, !job.running, let rows = job.result, rows.contains(where: \.changed), rows.allSatisfy({ $0.problem == nil }) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename \(rows.filter(\.changed).count) file(s)?"
        alert.informativeText = "Apply the displayed preview. Existing destinations will not be replaced. Undo remains available for the current session."
        alert.addButton(withTitle: "Rename Files"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        mutate { BulkRenameEngine.apply(rows) }
    }
    func undo() {
        guard !mutating, !undoChanges.isEmpty else { return }
        let changes = undoChanges
        mutate { BulkRenameEngine.undo(changes) }
    }
    private func mutate(_ operation: @escaping @Sendable () -> RenameOutcome) {
        mutating = true
        mutationTask = Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) { operation() }.value
            guard let self else { return }
            if !outcome.preservePreviousUndo { self.undoChanges = outcome.outstanding }
            self.operationStatus = outcome.message
            self.job.result = nil; self.mutating = false
        }
    }
}
struct BulkRenameView: View {
    @ObservedObject var module: BulkRenameModule
    @ObservedObject var job: ToolJob<[RenameCandidate]>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Choose Files… (\(module.paths.count) selected)") { module.choose() }.disabled(module.mutating || job.running)
            VStack(spacing: 6) {
                TextField("Find literal text (optional)", text: $module.find)
                TextField("Replace with", text: $module.replacement)
                TextField("Prefix", text: $module.prefix)
                TextField("Suffix", text: $module.suffix)
                Toggle("Preserve final file extension", isOn: $module.preserveExtension)
                Toggle("Add 001_, 002_… in sorted path order", isOn: $module.number)
            }.textFieldStyle(.roundedBorder).font(.caption).disabled(module.mutating)
            FlowLayout {
                Button("Preview Names") { module.preview() }.disabled(module.paths.isEmpty || job.running || module.mutating)
                Button("Apply Preview") { module.apply() }.disabled(module.mutating || job.running || !(job.result?.contains(where: \.changed) ?? false) || (job.result?.contains { $0.problem != nil } ?? true))
                Button("Undo Last Rename") { module.undo() }.disabled(module.mutating || job.running || module.undoChanges.isEmpty)
            }.buttonStyle(.bordered).controlSize(.small)
            if module.mutating || job.running { ProgressView().controlSize(.small) }
            Text(module.operationStatus.isEmpty ? job.status : module.operationStatus).font(.caption).fixedSize(horizontal: false, vertical: true)
            if let rows = job.result {
                NativeScroll(height: 230) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.source).foregroundStyle(.secondary)
                                Text("→ " + (row.destination as NSString).lastPathComponent)
                                if let problem = row.problem { Text(problem).foregroundStyle(.red) }
                                else if !row.changed { Text("Unchanged").foregroundStyle(.secondary) }
                            }.font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Text("Up to 100 regular files. No recursive folder renaming or case-only renames. Collisions are checked conservatively without case distinctions. Undo will refuse changed files or occupied original paths.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
