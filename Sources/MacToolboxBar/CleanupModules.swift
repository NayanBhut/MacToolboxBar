import AppKit
import Foundation
import SwiftUI

// MARK: - App uninstaller

struct InstalledApp: Identifiable, Sendable {
    let id: String
    let name: String
    let path: String
}

@MainActor
final class AppUninstallerModule: Module, ObservableObject {
    let id = "apps.uninstall"
    let title = "App Uninstaller"
    let symbol = "app.badge.minus"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var apps: [InstalledApp] = []
    @Published var query: String = ""
    @Published var status: String = ""
    @Published var previewApp: InstalledApp?
    @Published var candidates: [UninstallCandidate] = []
    @Published var selectedPaths: Set<String> = []
    @Published var busy = false
    @Published var trashedItems: [TrashedAppItem] = []
    private var previewTask: Task<Void, Never>?
    private var previewWorker: Task<[UninstallCandidate], Never>?
    private var previewGeneration = 0
    private var operationInProgress = false

    var view: AnyView { AnyView(AppUninstallerView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { scan() }
    func stop() {
        previewGeneration += 1; previewTask?.cancel(); previewWorker?.cancel(); if !operationInProgress { busy = false }
    }

    var filtered: [InstalledApp] {
        guard !query.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    func scan() {
        let fm = FileManager.default
        var found: [InstalledApp] = []
        let dirs = ["/Applications", NSHomeDirectory() + "/Applications"]
        for dir in dirs {
            let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            for name in names where name.hasSuffix(".app") {
                let path = dir + "/" + name
                found.append(InstalledApp(
                    id: path,
                    name: name.replacingOccurrences(of: ".app", with: ""),
                    path: path
                ))
            }
        }
        apps = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func uninstall(_ app: InstalledApp) {
        guard !operationInProgress else { return }
        stop()
        previewApp = app; candidates = []; selectedPaths = [app.path]; busy = true
        status = "Measuring uninstall candidates…"
        let generation = previewGeneration
        let path = app.path
        let worker = Task.detached(priority: .utility) { UninstallPlan.collect(appPath: path) }
        previewWorker = worker
        previewTask = Task { [weak self] in
            let items = await worker.value
            guard !Task.isCancelled, let self, generation == self.previewGeneration else { return }
            self.candidates = items; self.busy = false
            self.status = "Review each path before moving it to Trash. Related data is optional."
        }
    }
    func trashSelected() {
        guard !busy, let app = previewApp else { return }
        let selection = candidates.filter { selectedPaths.contains($0.path) }
        guard !selection.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Move \(selection.count) selected item(s) to Trash?"
        alert.informativeText = "Review for \(app.name). You can restore this operation while the items remain in Trash. Quit the app first to avoid recreated files."
        alert.addButton(withTitle: "Move to Trash"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        busy = true; operationInProgress = true
        LongRunningTasks.shared.begin(id: "uninstall.trash", label: "Moving \(app.name) to Trash")
        previewTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { UninstallPlan.trash(selection) }.value
            guard let self else { return }
            self.trashedItems = result.items
            self.status = "Moved \(result.items.count) item(s)." + (result.errors.isEmpty ? "" : "\n" + result.errors.joined(separator: "\n"))
            LongRunningTasks.shared.end(id: "uninstall.trash", notifyTitle: result.errors.isEmpty ? "Moved to Trash" : "Some items couldn't be moved", notifyBody: result.errors.isEmpty ? "Moved \(result.items.count) item(s) for \(app.name)." : "Moved \(result.items.count) item(s) for \(app.name); \(result.errors.count) error(s) — see the card.")
            self.previewApp = nil; self.candidates = []; self.busy = false; self.operationInProgress = false; self.scan()
        }
    }
    func restoreLast() {
        guard !busy else { return }
        busy = true; operationInProgress = true
        LongRunningTasks.shared.begin(id: "uninstall.restore", label: "Restoring from Trash")
        let items = trashedItems
        previewTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { UninstallPlan.restore(items) }.value
            guard let self else { return }
            self.trashedItems = result.items
            self.status = result.errors.isEmpty ? "Restored the last operation." : result.errors.joined(separator: "\n")
            LongRunningTasks.shared.end(id: "uninstall.restore", notifyTitle: result.errors.isEmpty ? "Restored from Trash" : "Restore needs attention", notifyBody: result.errors.isEmpty ? "The last uninstall was moved back." : "\(result.errors.count) item(s) could not be restored — see the card.")
            self.busy = false; self.operationInProgress = false; self.scan()
        }
    }

}

struct AppUninstallerView: View {
    @ObservedObject var module: AppUninstallerModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Search apps…", text: $module.query)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                Text("\(module.filtered.count)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            NativeScroll(height: 210) {
                VStack(spacing: 6) {
                    ForEach(module.filtered.prefix(60)) { app in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                                .resizable()
                                .frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                                Text(app.path)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button("Review…") { module.uninstall(app) }.disabled(module.busy)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.red)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                    }
                }
                .padding(8)
            }
            .frame(height: 210)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))

            if let app = module.previewApp {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Uninstall review: \(app.name)").font(.headline)
                    Text("Exact bundle-ID matches only. Shared group containers and guessed name matches are excluded. Sizes are allocated bytes and may not equal reclaimable space.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(module.candidates) { candidate in
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle(isOn: Binding(get: { module.selectedPaths.contains(candidate.path) }, set: { if $0 { module.selectedPaths.insert(candidate.path) } else { module.selectedPaths.remove(candidate.path) } })) {
                                Text(candidate.path).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                            Text(candidate.bytes.map(InspectionSupport.bytes) ?? "Size unavailable")
                                .foregroundStyle(.secondary)
                            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: candidate.path)]) }
                        }.font(.caption)
                    }
                    FlowLayout {
                        Button("Move Selected to Trash") { module.trashSelected() }.disabled(module.busy || module.selectedPaths.isEmpty || module.candidates.isEmpty)
                        Button("Cancel Review") { module.stop(); module.previewApp = nil; module.candidates = [] }.disabled(module.busy)
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            if !module.trashedItems.isEmpty {
                Button("Restore Last Uninstall") { module.restoreLast() }.disabled(module.busy)
            }
            if module.busy { ProgressView().controlSize(.small) }
            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Homebrew

@MainActor
final class HomebrewModule: Module, ObservableObject {
    let id = "dev.brew"
    let title = "Homebrew"
    let symbol = "cup.and.saucer"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var output: String = ""
    @Published var status: String = ""

    var view: AnyView { AnyView(HomebrewView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func outdated() {
        status = "Checking outdated…"
        ShellRunner.run("brew outdated --verbose 2>&1 | head -40") { [weak self] out in
            guard let self else { return }
            self.output = out.isEmpty ? "(nothing outdated)" : out
            self.status = ""
        }
    }

    func services() {
        status = "Listing services…"
        ShellRunner.run("brew services list 2>&1 | head -40") { [weak self] out in
            guard let self else { return }
            self.output = out
            self.status = ""
        }
    }

    func updateAll() {
        status = "Opening Terminal for brew upgrade…"
        let script = "tell application \"Terminal\"\nactivate\ndo script \"brew update && brew upgrade && brew cleanup\"\nend tell"
        let p = Process()
        p.launchPath = "/usr/bin/osascript"
        p.arguments = ["-e", script]
        try? p.run()
    }
}

struct HomebrewView: View {
    @ObservedObject var module: HomebrewModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8) {
                Button("Check Outdated") { module.outdated() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Services") { module.services() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Update All…") { module.updateAll() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            if !module.output.isEmpty {
                NativeScroll(height: 120) {
                    Text(module.output)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(height: 120)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            }
        }
    }
}
