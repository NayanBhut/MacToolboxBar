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
        LongRunningTasks.shared.begin(id: "cleaner.purge", label: "Purging memory")
        status = "Requesting admin rights…"
        let p = Process()
        p.launchPath = "/usr/bin/osascript"
        p.arguments = ["-e", "do shell script \"/usr/bin/purge\" with administrator privileges"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do { try p.run(); p.waitUntilExit() } catch {
                DispatchQueue.main.async {
                    self?.status = "Failed: \(error.localizedDescription)"
                    LongRunningTasks.shared.end(id: "cleaner.purge", notifyTitle: "Purge failed", notifyBody: error.localizedDescription)
                }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                let ok = p.terminationStatus == 0
                self?.status = ok
                    ? "Memory purged — inactive RAM reclaimed."
                    : (out.isEmpty ? "Purge cancelled or failed." : out)
                LongRunningTasks.shared.end(id: "cleaner.purge", notifyTitle: ok ? "Memory purged" : "Purge didn't finish", notifyBody: ok ? "Inactive RAM reclaimed." : "Open the Cleaner card for details.")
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
            DisplayModule(),
            FileUseModule(),
            ChecksumModule(),
            FileCompareModule(),
            BulkRenameModule(),
            StorageExplorerModule(),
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
            TopFoldersModule(),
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
            BinaryClockModule(),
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
            GenericModule(id: "launcher", title: "Open App or File", symbol: "doc.text.magnifyingglass", presets: [.power, .developer], details: "Open any app, file or folder from one picker."),
            StartupInspectorModule(),
            GenericModule(id: "menu.hider", title: "Menu Bar Settings", symbol: "eye.slash", presets: [.general, .power], details: "Open menu bar settings to tidy up icons."),
            GenericModule(id: "automation", title: "Automator Shortcut", symbol: "gearshape.2", presets: [.power, .developer], details: "Open Automator to build or run automations."),
            TextWorkbenchModule(),
            AISessionsModule(),
            GenericModule(id: "version.switcher", title: "Active Runtime Versions", symbol: "arrow.triangle.swap", presets: [.developer], details: "Check which Node, Python and Java versions are active."),
            GenericModule(id: "ssh.shortcuts", title: "SSH & Hosts Shortcuts", symbol: "terminal", presets: [.developer], details: "Open your ~/.ssh/config to manage host shortcuts."),
            GenericModule(id: "plugins", title: "App Folder", symbol: "puzzlepiece", presets: [.power, .developer], details: "Reveal the Mac Toolbox app folder in Finder.")
        ]
    }
}
