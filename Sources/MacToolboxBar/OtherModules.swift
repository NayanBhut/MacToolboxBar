import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - Quick Toggles

@MainActor
final class QuickTogglesModule: Module, ObservableObject {
    let id = "quick.toggles"
    let title = "Quick Toggles"
    let symbol = "switch.2"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var darkMode = false
    @Published var keepingAwake = false
    private var caffeinate: Process?
    private var awakeSubscription: AnyCancellable?
    private var darkModeSeeded = false

    var view: AnyView { AnyView(QuickTogglesView(module: self)) }

    func commands() -> [Command] {
        [
            Command(title: "Toggle Dark Mode", keywords: ["dark", "light", "appearance"]) { [weak self] in self?.toggleDarkMode() },
            Command(title: "Keep Awake", keywords: ["caffeinate", "sleep", "awake"]) { [weak self] in self?.toggleKeepAwake() }
        ]
    }

    func start() {
        guard awakeSubscription == nil, !darkModeSeeded else { return }
        awakeSubscription = AnyCancellable {}   // placeholder so this runs once
        darkModeSeeded = true
        // start() runs while AppState.shared is still initializing — defer registry lookups.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let awake = AppState.shared.allModules.first(where: { $0.id == "system.awake" }) as? KeepAwakeModule {
                self.awakeSubscription = awake.$isAwake
                    .removeDuplicates()
                    .sink { [weak self] on in self?.keepingAwake = on }
                self.keepingAwake = awake.isAwake
            }
            ShellRunner.run("defaults read -g AppleInterfaceStyle 2>/dev/null") { [weak self] out in
                self?.darkMode = out.contains("Dark")
            }
        }
    }
    func stop() {}

    /// The Keep Awake button shares one caffeinate session with the Keep Awake module.
    var awakeActive: Bool {
        keepingAwake
    }

    func toggleDarkMode() {
        darkMode.toggle()
        let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(darkMode)"
        let p = Process()
        p.launchPath = "/usr/bin/osascript"
        p.arguments = ["-e", script]
        try? p.run()
    }

    func toggleKeepAwake() {
        if let awake = AppState.shared.allModules.first(where: { $0.id == "system.awake" }) as? KeepAwakeModule {
            if awake.isActive {
                awake.stopAwake()
            } else {
                awake.startIndefinitely()
            }
            keepingAwake = awake.isActive
        } else {
            setKeepAwake(!keepingAwake)
        }
    }

    func setKeepAwake(_ on: Bool) {
        if on {
            let p = Process()
            p.launchPath = "/usr/bin/caffeinate"
            p.arguments = ["-d"]
            try? p.run()
            caffeinate = p
            keepingAwake = true
        } else {
            caffeinate?.terminate()
            caffeinate = nil
            keepingAwake = false
        }
    }
}

struct QuickTogglesView: View {
    @ObservedObject var module: QuickTogglesModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout {
                Button(module.darkMode ? "Dark Mode: On" : "Dark Mode: Off") { module.toggleDarkMode() }
                Button(module.awakeActive ? "Keep Awake: On" : "Keep Awake: Off") { module.toggleKeepAwake() }
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - Clipboard history

@MainActor
final class ClipboardModule: Module, ObservableObject {
    let id = "clipboard"
    let title = "Clipboard History"
    let symbol = "doc.on.clipboard"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var items: [String] = []
    @Published var query: String = ""
    @Published var pinned: [String] = []
    private var timer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount

    var view: AnyView { AnyView(ClipboardView(module: self)) }

    func commands() -> [Command] {
        [Command(title: "Clear Clipboard History", keywords: ["clipboard", "clear"]) { [weak self] in self?.clear() }]
    }

    func start() {
        lastChangeCount = NSPasteboard.general.changeCount
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount
        guard let text = pb.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.count < 10_000 else { return }
        if items.first != text {
            items.insert(text, at: 0)
            if items.count > 20 { items.removeLast() }
        }
    }

    func clear() { items.removeAll() }

    func togglePin(_ text: String) {
        if let index = pinned.firstIndex(of: text) {
            pinned.remove(at: index)
        } else {
            pinned.insert(text, at: 0)
        }
    }

    var searchResults: [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return items.filter { !pinned.contains($0) }
        }
        return items.filter { $0.localizedCaseInsensitiveContains(trimmed) }
    }

    func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastChangeCount = pb.changeCount
    }
}

struct ClipboardView: View {
    @ObservedObject var module: ClipboardModule

    private var visible: [String] {
        Array(module.searchResults.prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if module.items.isEmpty && module.pinned.isEmpty {
                Text("Nothing captured yet — copy some text and it lands here.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    TextField("Search history…", text: $module.query)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Text("\(module.items.count) items")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                if module.query.isEmpty, !module.pinned.isEmpty {
                    Text("Pinned")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    ForEach(module.pinned, id: \.self) { item in
                        row(item, pinned: true)
                    }
                }

                if module.searchResults.isEmpty {
                    Text(module.query.isEmpty ? "No background items." : "No matches.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(visible.enumerated()), id: \.offset) { _, item in
                        row(item, pinned: module.pinned.contains(item))
                    }
                    if module.searchResults.count > visible.count {
                        Text("+ \(module.searchResults.count - visible.count) more — search to narrow.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Clear History") { module.clear() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Clear Pins") { module.pinned.removeAll() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(module.pinned.isEmpty)
            }
        }
    }

    private func row(_ item: String, pinned: Bool) -> some View {
        HStack(spacing: 6) {
            Text(item.replacingOccurrences(of: "\n", with: " "))
                .font(.system(size: 11.5))
                .lineLimit(1)
            Spacer()
            Button {
                module.togglePin(item)
            } label: {
                Image(systemName: pinned ? "star.fill" : "star")
                    .font(.system(size: 10))
                    .foregroundStyle(pinned ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(pinned ? "Unpin" : "Pin")
            Button("Copy") { module.copy(item) }
                .buttonStyle(.borderless)
                .controlSize(.small)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

// MARK: - Cleaner

@MainActor
final class CleanerModule: Module, ObservableObject {
    let id = "cleaner"
    let title = "Cleaner"
    let symbol = "trash.circle"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var status: String = ""

    var view: AnyView { AnyView(CleanerView(module: self)) }
    func commands() -> [Command] {
        [Command(title: "Free Memory", keywords: ["memory", "clean", "ram", "purge"]) { [weak self] in self?.purgeMemory() }]
    }
    func start() {}
    func stop() {}

    func purgeMemory() {
        status = "Requesting admin rights…"
        let p = Process()
        p.launchPath = "/usr/bin/osascript"
        p.arguments = ["-e", "do shell script \"/usr/bin/purge\" with administrator privileges"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do { try p.run(); p.waitUntilExit() } catch {
                DispatchQueue.main.async { self?.status = "Failed: \(error.localizedDescription)" }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                self?.status = p.terminationStatus == 0
                    ? "Memory purged — inactive RAM reclaimed."
                    : (out.isEmpty ? "Purge cancelled or failed." : out)
            }
        }
    }
}

struct CleanerView: View {
    @ObservedObject var module: CleanerModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Reclaim inactive RAM now, or hand caches and logs to Mole Cleaner.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Button("Purge Memory") { module.purgeMemory() }
                .buttonStyle(.bordered)
            if !module.status.isEmpty {
                Text(module.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

enum Modules {
    @MainActor static func all() -> [any Module] {
        [
            SystemStatsModule(),
            ProjectResourceModule(),
            SigningDoctorModule(),
            ChangeInspectorModule(),
            EnvironmentInspectorModule(),
            SleepDetectiveModule(),
            DiskExplainerModule(),
            AudioSourceModule(),
            BrowserTabsModule(),
            MoleCleanerModule(),
            QuickTogglesModule(),
            ClipboardModule(),
            CleanerModule(),
            PortProcessModule(),
            DeveloperToolsModule(),
            DevCacheModule(),
            EncodingToolsModule(),
            ScreenshotOCRModule(),
            PomodoroModule(),
            ContextProfilesModule(),
            PrivacyMonitorModule(),
            CalendarModule(),
            WindowManagerModule(),
            PrivilegedOpsModule(),
            DiskUsageModule(),
            BatteryModule(),
            TrashModule(),
            SystemPowerModule(),
            NetworkInfoModule(),
            SpeedTestModule(),
            PingModule(),
            AppUninstallerModule(),
            HomebrewModule(),
            KeepAwakeModule(),
            ScreenshotModule(),
            ColorPickerModule(),
            QRCodeModule(),
            FocusModule(),
            MenuBarClockModule(),
            GitDashboardModule(),
            JSONToolsModule(),
            DockerModule(),
            ScratchpadModule(),
            PasswordGeneratorModule(),
            UnitConverterModule(),
            TimezonesModule(),
            SnippetsModule(),
            ClipboardInspectorModule(),
            SoftwareUpdateModule(),
            LaunchAgentsModule(),
            DeepCleanModule(),
            SettingsBackupModule(),
            GenericModule(id: "launcher", title: "Launcher & File Shelf", symbol: "doc.text.magnifyingglass", presets: [.power, .developer], details: "Open any app, file or folder from one picker."),
            GenericModule(id: "startup.largefiles", title: "Startup Items & Large Files", symbol: "internaldrive", presets: [.power], details: "Jump to Login Items to manage what starts with your Mac."),
            GenericModule(id: "menu.hider", title: "Menu Bar Icon Hider", symbol: "eye.slash", presets: [.general, .power], details: "Open menu bar settings to tidy up icons."),
            GenericModule(id: "automation", title: "Automation & Profiles", symbol: "gearshape.2", presets: [.power, .developer], details: "Open Automator to build or run automations."),
            GenericModule(id: "ai.quickactions", title: "AI Quick Actions", symbol: "sparkles", presets: [.general, .power, .developer], details: "Check clipboard contents and hand them to your AI tool."),
            GenericModule(id: "version.switcher", title: "Version Switcher", symbol: "arrow.triangle.swap", presets: [.developer], details: "Check which Node, Python and Java versions are active."),
            GenericModule(id: "ssh.shortcuts", title: "SSH & Hosts Shortcuts", symbol: "terminal", presets: [.developer], details: "Open your ~/.ssh/config to manage host shortcuts."),
            GenericModule(id: "plugins", title: "Plugins & Shortcuts", symbol: "puzzlepiece", presets: [.power, .developer], details: "Extension point for adding your own tools.")
        ]
    }
}
