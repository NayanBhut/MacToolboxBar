import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Software update check

@MainActor
final class SoftwareUpdateModule: Module, ObservableObject {
    let id = "sw.update"
    let title = "Software Update"
    let symbol = "arrow.down.circle"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var output: String = ""
    @Published var status: String = ""
    @Published var checking = false

    var view: AnyView { AnyView(SoftwareUpdateView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func check() {
        guard !checking else { return }
        checking = true
        status = "Asking Apple — first check can take ~20 seconds…"
        ShellRunner.run("softwareupdate -l 2>&1 | head -40") { [weak self] out in
            guard let self else { return }
            self.checking = false
            let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.contains("No new software") {
                self.output = "Your Mac is up to date ✓"
                self.status = ""
            } else {
                self.output = trimmed
                self.status = trimmed.isEmpty ? "No response from Apple." : ""
            }
        }
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preferences.softwareupdate?client=softwareupdateapp") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct SoftwareUpdateView: View {
    @ObservedObject var module: SoftwareUpdateModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(module.checking ? "Checking…" : "Check Now") { module.check() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(module.checking)
                Button("Open Software Update") { module.openSettings() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            if !module.output.isEmpty {
                NativeScroll(height: 110) {
                    Text(module.output)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(height: 110)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            }
        }
    }
}

// MARK: - Launch agents manager

struct AgentItem: Identifiable {
    let id: String
    let name: String
    let path: String
    let enabled: Bool
}

@MainActor
final class LaunchAgentsModule: Module, ObservableObject {
    let id = "agents.manager"
    let title = "Launch Agents"
    let symbol = "list.bullet.rectangle"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var agents: [AgentItem] = []
    @Published var status: String = ""

    var view: AnyView { AnyView(LaunchAgentsView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    func refresh() {
        let fm = FileManager.default
        let dir = NSHomeDirectory() + "/Library/LaunchAgents"
        let names = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        var items: [AgentItem] = []
        for name in names {
            if name.hasSuffix(".plist") {
                items.append(AgentItem(id: name, name: String(name.dropLast(6)), path: dir + "/" + name, enabled: true))
            } else if name.hasSuffix(".plist.disabled") {
                items.append(AgentItem(id: name, name: String(name.dropLast(".plist.disabled".count)), path: dir + "/" + name, enabled: false))
            }
        }
        agents = items
        status = items.isEmpty ? "No user agents in ~/Library/LaunchAgents." : ""
    }

    func setEnabled(_ item: AgentItem, _ on: Bool) {
        let target: String
        if on {
            target = item.path.hasSuffix(".disabled") ? String(item.path.dropLast(".disabled".count)) : item.path
        } else {
            target = item.path.hasSuffix(".disabled") ? item.path : item.path + ".disabled"
        }
        do {
            try FileManager.default.moveItem(atPath: item.path, toPath: target)
            status = "\(item.name) \(on ? "enabled" : "disabled") — applies at next login."
            refresh()
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }

    func revealFolder() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: NSHomeDirectory() + "/Library/LaunchAgents")
    }
}

struct LaunchAgentsView: View {
    @ObservedObject var module: LaunchAgentsModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NativeScroll(height: 150) {
                VStack(spacing: 6) {
                    if module.agents.isEmpty {
                        Text(module.status.isEmpty ? "No agents." : module.status)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(8)
                    } else {
                        ForEach(module.agents) { agent in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(agent.enabled ? Color.green : Color.secondary.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                Text(agent.name)
                                    .font(.system(size: 12))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button(agent.enabled ? "Disable" : "Enable") {
                                    module.setEnabled(agent, !agent.enabled)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: 150)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))

            HStack(spacing: 8) {
                Button("Refresh") { module.refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Open Folder") { module.revealFolder() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if !module.status.isEmpty && !module.agents.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Deep clean

struct CleanTarget: Identifiable {
    enum Kind {
        case folderContents
        case unavailableSimulators
    }

    let id: String
    let name: String
    let path: String
    var bytes: UInt64?
    let needsConfirm: Bool
    let kind: Kind
}

@MainActor
final class DeepCleanModule: Module, ObservableObject {
    let id = "system.deepclean"
    let title = "Deep Clean"
    let symbol = "sparkles.rectangle.stack"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var targets: [CleanTarget] = DeepCleanModule.defaultTargets
    @Published var status: String = ""
    @Published var busy = false

    var view: AnyView { AnyView(DeepCleanView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    private static var defaultTargets: [CleanTarget] {
        let home = NSHomeDirectory()
        return [
            CleanTarget(id: "derived", name: "Xcode DerivedData", path: home + "/Library/Developer/Xcode/DerivedData", bytes: nil, needsConfirm: false, kind: .folderContents),
            CleanTarget(id: "devicesupport", name: "Xcode Device Support", path: home + "/Library/Developer/Xcode/iOS DeviceSupport", bytes: nil, needsConfirm: false, kind: .folderContents),
            CleanTarget(id: "mail", name: "Mail Downloads", path: home + "/Library/Containers/com.apple.mail/Data/Library/Mail Downloads", bytes: nil, needsConfirm: false, kind: .folderContents),
            CleanTarget(id: "backups", name: "iPhone Backups", path: home + "/Library/Application Support/MobileSync/Backup", bytes: nil, needsConfirm: true, kind: .folderContents),
            CleanTarget(id: "sims", name: "Unavailable Simulators", path: "", bytes: nil, needsConfirm: false, kind: .unavailableSimulators)
        ]
    }

    func measure() {
        busy = true
        LongRunningTasks.shared.begin(id: "deepclean.measure", label: "Measuring Deep Clean targets")
        status = "Measuring…"
        let cmd = """
        for pair in "derived|$HOME/Library/Developer/Xcode/DerivedData" "devicesupport|$HOME/Library/Developer/Xcode/iOS DeviceSupport" "mail|$HOME/Library/Containers/com.apple.mail/Data/Library/Mail Downloads" "backups|$HOME/Library/Application Support/MobileSync/Backup"; do k="${pair%%|*}"; p="${pair#*|}"; s=$(du -sk "$p" 2>/dev/null | cut -f1); echo "$k|${s:-0}"; done
        """
        ShellRunner.run(cmd) { [weak self] out in
            guard let self else { return }
            for line in out.split(separator: "\n") {
                let parts = line.split(separator: "|", maxSplits: 1)
                guard parts.count == 2, let kb = UInt64(parts[1]) else { continue }
                if let index = self.targets.firstIndex(where: { $0.id == String(parts[0]) }) {
                    self.targets[index].bytes = kb * 1024
                }
            }
            self.busy = false
            self.status = ""
            LongRunningTasks.shared.end(id: "deepclean.measure")
        }
    }

    func clean(_ target: CleanTarget) {
        if target.needsConfirm {
            let alert = NSAlert()
            alert.messageText = "Delete \(target.name.lowercased())?"
            alert.informativeText = "These can only be regenerated by re-syncing your devices."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        busy = true
        LongRunningTasks.shared.begin(id: "deepclean.clean", label: "Cleaning \(target.name)")
        let name = target.name
        switch target.kind {
        case .folderContents:
            let quoted = ShellRunner.quote(target.path)
            ShellRunner.run("find \(quoted) -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null; echo ok") { [weak self] _ in
                guard let self else { return }
                self.busy = false
                self.status = "Cleared \(name)."
                LongRunningTasks.shared.end(id: "deepclean.clean", notifyTitle: "Deep Clean finished", notifyBody: "Cleared \(name).")
                self.measure()
            }
        case .unavailableSimulators:
            ShellRunner.run("xcrun simctl delete unavailable 2>&1") { [weak self] out in
                guard let self else { return }
                let ok = !out.contains("error")
                self.busy = false
                self.status = ok ? "Unused simulators deleted." : "simctl: \(out)"
                LongRunningTasks.shared.end(id: "deepclean.clean", notifyTitle: ok ? "Deep Clean finished" : "Deep Clean needs attention", notifyBody: ok ? "Unused simulators deleted." : "simctl reported an error — see the card.")
            }
        }
    }

    func reveal(_ target: CleanTarget) {
        guard !target.path.isEmpty else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: target.path)
    }
}

struct DeepCleanView: View {
    @ObservedObject var module: DeepCleanModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 6) {
                ForEach(module.targets) { target in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(target.name)
                                .font(.system(size: 12, weight: .medium))
                            if target.needsConfirm {
                                Text("Deletion needs confirming")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(sizeText(target))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Button("Clean") { module.clean(target) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.red)
                        if !target.path.isEmpty {
                            Button("Reveal") { module.reveal(target) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                }
            }

            HStack(spacing: 8) {
                Button("Re-measure") { module.measure() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                if module.busy {
                    Text("Working…").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                if !module.status.isEmpty {
                    Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func sizeText(_ target: CleanTarget) -> String {
        guard let bytes = target.bytes else { return target.kind == .unavailableSimulators ? "—" : "…" }
        if bytes == 0 { return "empty" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

// MARK: - Settings backup (export / import)

struct ToolboxSettings: Codable {
    var enabled: [String] = []
    var disabled: [String] = []
    var favorites: [String] = []
    var preset: String?
    var clockFormatIndex: Int?
    var panelCategory: String?
    var menuBarMode: String?
    var appIconStyle: String?
    var showAppInDock: Bool?
    var pomodoroDurationSeconds: Int?
    var snippets: [String] = []
    var worldClocks: [String] = []
}

@MainActor
final class SettingsBackupModule: Module, ObservableObject {
    let id = "dev.settingsio"
    let title = "Settings Backup"
    let symbol = "externaldrive.badge.icloud"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var status: String = "Export writes your setup to JSON; import applies it here."

    var view: AnyView { AnyView(SettingsBackupView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    private var current: ToolboxSettings {
        let d = UserDefaults.standard
        var s = ToolboxSettings()
        s.enabled = d.stringArray(forKey: "enabledModules") ?? []
        s.disabled = d.stringArray(forKey: "disabledModules") ?? []
        s.favorites = d.stringArray(forKey: "favoriteModules") ?? []
        s.preset = d.string(forKey: "selectedPreset")
        s.clockFormatIndex = d.object(forKey: "clockFormatIndex") as? Int
        s.panelCategory = d.string(forKey: "panelCategory")
        s.menuBarMode = d.string(forKey: "menuBarMode")
        s.appIconStyle = d.string(forKey: "toolboxAppIcon")
        s.showAppInDock = d.object(forKey: "showAppInDock") as? Bool
        s.pomodoroDurationSeconds = d.object(forKey: "pomodoro.durationSeconds") as? Int
        s.snippets = d.stringArray(forKey: "textSnippets") ?? []
        s.worldClocks = d.stringArray(forKey: "worldClockZones") ?? []
        return s
    }

    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.json]
        panel.nameFieldStringValue = "MacToolboxSettings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try JSONEncoder().encode(current).write(to: url)
            status = "Exported to \(url.lastPathComponent)."
        } catch {
            status = "Export failed: \(error.localizedDescription)"
        }
    }

    func importAndApply() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try JSONDecoder().decode(ToolboxSettings.self, from: Data(contentsOf: url))
            apply(imported)
            status = "Imported — restarting the app…"
            relaunch()
        } catch {
            status = "Import failed: this file is not a toolbox export."
        }
    }

    private func apply(_ s: ToolboxSettings) {
        let d = UserDefaults.standard
        d.set(s.enabled, forKey: "enabledModules")
        d.set(s.disabled, forKey: "disabledModules")
        d.set(s.favorites, forKey: "favoriteModules")
        if let preset = s.preset { d.set(preset, forKey: "selectedPreset") }
        if let clock = s.clockFormatIndex { d.set(clock, forKey: "clockFormatIndex") }
        if let panel = s.panelCategory { d.set(panel, forKey: "panelCategory") }
        if let mode = s.menuBarMode { d.set(mode, forKey: "menuBarMode") }
        if let icon = s.appIconStyle.flatMap(ToolboxIconStyle.init(rawValue:)) { AppIconOptions.shared.apply(icon) }
        if let show = s.showAppInDock { AppIconOptions.shared.showInDock = show }
        if let duration = s.pomodoroDurationSeconds, (1...86400).contains(duration) { d.set(duration, forKey: "pomodoro.durationSeconds") }
        d.set(s.snippets, forKey: "textSnippets")
        d.set(s.worldClocks, forKey: "worldClockZones")
    }

    private func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.launchPath = "/bin/zsh"
        p.arguments = ["-c", "sleep 1; open -n \(ShellRunner.quote(path))"]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApp.terminate(nil)
        }
    }
}

struct SettingsBackupView: View {
    @ObservedObject var module: SettingsBackupModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("Export…") { module.export() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Import & Apply…") { module.importAndApply() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            Text(module.status)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
