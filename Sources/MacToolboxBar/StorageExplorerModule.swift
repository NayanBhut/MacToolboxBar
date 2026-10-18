import AppKit
import Darwin
import Foundation
import SwiftUI

struct StorageTreeEntry: Identifiable, Sendable {
    let path: String
    let parent: String
    let directory: Bool
    var allocated: UInt64 = 0
    var logical: UInt64 = 0
    var files = 0
    var id: String { path }
}
struct StorageTree: Sendable {
    let root: String
    let entries: [String: StorageTreeEntry]
    let notices: [String]
    let scanned: Int
    func children(_ path: String) -> [StorageTreeEntry] {
        entries.values.filter { $0.parent == path && $0.path != path }.sorted {
            $0.allocated == $1.allocated ? $0.path < $1.path : $0.allocated > $1.allocated
        }
    }
}
enum StorageTreeScanner {
    static func rootPath(_ path: String) -> String? {
        guard let directory = InspectionSupport.directory(FileToolSupport.path(path)), let physical = realpath(directory, nil) else { return nil }
        defer { free(physical) }
        return String(cString: physical)
    }
    static func scan(_ path: String, limit: Int = 50_000, seconds: TimeInterval = 20) throws -> StorageTree {
        guard let root = rootPath(path) else { throw FileToolError("Choose an existing folder.") }
        var rootStat = stat()
        guard lstat(root, &rootStat) == 0 else { throw FileToolError("Cannot read folder metadata.") }
        var notices: [String] = []; var omitted = 0
        var entries = [root: StorageTreeEntry(path: root, parent: root, directory: true)]
        let fm = FileManager.default
        guard let iterator = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [], errorHandler: { _, _ in omitted += 1; return true }) else { throw FileToolError("Cannot enumerate this folder.") }
        var seen: Set<String> = []; var scanned = 0; var links = 0; var otherVolumes = 0
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        for case let url as URL in iterator {
            try Task.checkCancellation()
            if scanned >= limit || ProcessInfo.processInfo.systemUptime >= deadline { notices.append("Scan limit reached (\(limit) entries / \(Int(seconds)) seconds). Totals are partial."); break }
            if iterator.level > 64 { iterator.skipDescendants(); omitted += 1; continue }
            scanned += 1
            var info = stat()
            guard lstat(url.path, &info) == 0 else { omitted += 1; continue }
            let kind = info.st_mode & S_IFMT
            if kind == S_IFLNK { links += 1; iterator.skipDescendants(); continue }
            if info.st_dev != rootStat.st_dev { otherVolumes += 1; iterator.skipDescendants(); continue }
            let directory = kind == S_IFDIR
            guard directory || kind == S_IFREG else { omitted += 1; continue }
            let parent = url.deletingLastPathComponent().path
            var entry = StorageTreeEntry(path: url.path, parent: parent, directory: directory)
            if !directory {
                let identity = "\(info.st_dev):\(info.st_ino)"
                if seen.insert(identity).inserted {
                    entry.logical = UInt64(max(0, info.st_size))
                    entry.allocated = UInt64(max(0, info.st_blocks)) * 512
                }
                entry.files = 1
                var ancestor = parent
                while var item = entries[ancestor] {
                    item.allocated += entry.allocated; item.logical += entry.logical; item.files += 1
                    entries[ancestor] = item
                    if ancestor == root { break }
                    ancestor = item.parent
                }
            }
            entries[url.path] = entry
        }
        if omitted > 0 { notices.append("\(omitted) inaccessible, unsupported or over-depth entries were skipped; totals may be partial.") }
        if links > 0 { notices.append("\(links) symbolic links were skipped. Links are never followed.") }
        if otherVolumes > 0 { notices.append("\(otherVolumes) entries on other volumes were skipped.") }
        return StorageTree(root: root, entries: entries, notices: notices, scanned: scanned)
    }
}
@MainActor final class StorageExplorerModule: Module, ObservableObject {
    let id = "system.storageexplorer"
    let title = "Storage Explorer"
    let symbol = "chart.bar.xaxis"
    let info = "Browse a size-sorted folder tree inspired by ncdu. Drill down into cached scan results, compare logical and allocated bytes and reveal files. Nothing is deleted."
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var inputPath = ""
    @Published var currentPath = ""
    @Published var query = ""
    let job = ToolJob<StorageTree>()
    var view: AnyView { AnyView(StorageExplorerView(module: self, job: job)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() { job.cancel() }
    func scan() {
        let path = inputPath
        currentPath = StorageTreeScanner.rootPath(path) ?? ""; query = ""
        job.run { try StorageTreeScanner.scan(path) }
    }
}
struct StorageExplorerView: View {
    @ObservedObject var module: StorageExplorerModule
    @ObservedObject var job: ToolJob<StorageTree>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Folder to scan", text: $module.inputPath).textFieldStyle(.roundedBorder)
                Button("Choose…") { if let path = FileToolSupport.choose(files: false, directories: true).first { module.inputPath = path } }.fixedSize()
            }.disabled(job.running)
            FlowLayout {
                Button("Scan Folder") { module.scan() }.disabled(job.running || module.inputPath.isEmpty)
                if job.running { Button("Cancel") { job.cancel() } }
                if let tree = job.result {
                    Button("Root Folder") { module.currentPath = tree.root; module.query = "" }
                    Button("Up") { module.currentPath = tree.entries[module.currentPath]?.parent ?? tree.root; module.query = "" }.disabled(module.currentPath == tree.root)
                }
            }.buttonStyle(.bordered).controlSize(.small)
            if job.running { ProgressView().controlSize(.small) }
            Text(job.status).font(.caption).foregroundStyle(.secondary)
            if let tree = job.result, let selected = tree.entries[module.currentPath] {
                Text(selected.path).font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text("\(InspectionSupport.bytes(selected.allocated)) allocated · \(InspectionSupport.bytes(selected.logical)) logical · \(selected.files) file entries")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                TextField("Filter this folder", text: $module.query).textFieldStyle(.roundedBorder)
                let rows = tree.children(selected.path).filter { module.query.isEmpty || ($0.path as NSString).lastPathComponent.localizedCaseInsensitiveContains(module.query) }
                NativeScroll(height: 270) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(rows.prefix(250)) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                Text((row.directory ? "Folder: " : "File: ") + (row.path as NSString).lastPathComponent).font(.caption).fixedSize(horizontal: false, vertical: true)
                                ProgressView(value: Double(row.allocated), total: max(1, Double(selected.allocated)))
                                Text("\(InspectionSupport.bytes(row.allocated)) allocated · \(InspectionSupport.bytes(row.logical)) logical").font(.caption2).foregroundStyle(.secondary)
                                FlowLayout {
                                    if row.directory { Button("Open Folder") { module.currentPath = row.path; module.query = "" } }
                                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)]) }
                                }.buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                        if rows.isEmpty { Text("No matching entries in this scan.").font(.caption) }
                        if rows.count > 250 { Text("Showing 250 of \(rows.count) entries. Filter to narrow the list.").font(.caption) }
                    }
                }
                ForEach(tree.notices, id: \.self) { Text($0).font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                Text("Read-only scan: up to 50,000 entries / 20 seconds; stays on one volume. Hard-linked file bytes count once. Directory metadata is excluded. APFS clones and snapshots mean allocated totals are not guaranteed reclaimable space.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
