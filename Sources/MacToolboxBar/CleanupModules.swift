import AppKit
import Foundation
import SwiftUI

// MARK: - App uninstaller

struct InstalledApp: Identifiable {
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

    var view: AnyView { AnyView(AppUninstallerView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { scan() }
    func stop() {}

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
        let alert = NSAlert()
        alert.messageText = "Uninstall \(app.name)?"
        alert.informativeText = "The app moves to the Trash, along with its caches and preferences."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        status = "Uninstalling \(app.name)…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            var removed: [String] = []
            var failed: [String] = []

            func trash(_ path: String) {
                guard fm.fileExists(atPath: path) else { return }
                do {
                    try fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
                    removed.append(path)
                } catch {
                    failed.append(path)
                }
            }

            let bundleID = Bundle(path: app.path)?.bundleIdentifier
            trash(app.path)
            if let id = bundleID {
                let home = NSHomeDirectory()
                trash(home + "/Library/Caches/" + id)
                trash(home + "/Library/Preferences/" + id + ".plist")
                trash(home + "/Library/Application Support/" + id)
                trash(home + "/Library/Saved Application State/" + id + ".savedState")
                trash(home + "/Library/WebKit/" + id)
            }

            let removedCount = removed.count
            let failedCount = failed.count
            DispatchQueue.main.async {
                self?.scan()
                self?.status = failedCount == 0
                    ? "Moved \(removedCount) item(s) to Trash."
                    : "Removed \(removedCount), failed \(failedCount) (may need full disk access)."
            }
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
                            Button("Uninstall") { module.uninstall(app) }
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
