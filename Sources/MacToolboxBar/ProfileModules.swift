import AppKit
import Foundation
import SwiftUI

@MainActor
final class PomodoroModule: Module, ObservableObject {
    let id = "productivity.pomodoro"
    let title = "Pomodoro & Tasks"
    let symbol = "timer"
    let defaultPresets: Set<Preset> = [.general, .power]
    var menuBarTitle: String { "" }

    @Published var secondsLeft: Int = 25*60
    @Published var running = false
    @Published var tasks: [String] = ["Sample task"]
    @Published var newTask: String = ""
    private var timer: Timer?

    var view: AnyView { AnyView(PomodoroView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() { timer?.invalidate(); timer = nil }

    func startTimer() {
        guard !running else { return }
        running = true
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.secondsLeft > 0 { self.secondsLeft -= 1 }
                else { self.timer?.invalidate(); self.running = false }
            }
        }
    }
    func pause() { timer?.invalidate(); timer = nil; running = false }
    func reset() { pause(); secondsLeft = 25*60 }
    func addTask() {
        guard !newTask.isEmpty else { return }
        tasks.append(newTask)
        newTask = ""
    }
}

struct PomodoroView: View {
    @ObservedObject var module: PomodoroModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(time(module.secondsLeft)).font(.title2).monospacedDigit()
            HStack {
                Button("Start") { module.startTimer() }
                Button("Pause") { module.pause() }
                Button("Reset") { module.reset() }
            }
            .buttonStyle(.bordered)
            Divider()
            Text("Tasks").font(.subheadline).bold()
            ForEach(module.tasks, id: \.self) { Text("• \($0)") }
            HStack {
                TextField("New task", text: $module.newTask).textFieldStyle(.roundedBorder)
                Button("Add") { module.addTask() }
            }
        }
    }
    private func time(_ s: Int) -> String { String(format: "%02d:%02d", s/60, s%60) }
}

// MARK: Context profiles

@MainActor
final class ContextProfilesModule: Module, ObservableObject {
    let id = "context.profiles"
    let title = "Context Profiles"
    let symbol = "person.2"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }
    @Published var status: String = ""

    var view: AnyView { AnyView(ContextProfilesView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    private var toggles: QuickTogglesModule? {
        AppState.shared.allModules.first(where: { $0.id == "quick.toggles" }) as? QuickTogglesModule
    }
    private var awake: KeepAwakeModule? {
        AppState.shared.allModules.first(where: { $0.id == "system.awake" }) as? KeepAwakeModule
    }

    /// Writing the ByHost DND flag + NotificationCenter restart is the classic
    /// programmatic Do Not Disturb switch. On newer macOS versions it may be
    /// overridden by Focus settings — still the best scriptable hook available.
    private func setDND(_ on: Bool) {
        ShellRunner.run(
            "defaults -currentHost write ~/Library/Preferences/ByHost/com.apple.notificationcenterui doNotDisturb -bool \(on) && killall NotificationCenter 2>/dev/null; echo ok"
        ) { [weak self] _ in }
    }

    private func setDarkMode(_ on: Bool) {
        toggles?.darkMode = on
        ShellRunner.run("osascript -e 'tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)' 2>&1") { [weak self] _ in }
    }

    private func setDesktopIcons(_ visible: Bool) {
        ShellRunner.run("defaults write com.apple.finder CreateDesktop -bool \(visible); killall Finder 2>/dev/null; echo ok") { [weak self] _ in }
    }

    func runProfile(_ name: String) {
        switch name {
        case "Coding Mode":
            setDarkMode(true)
            awake?.startIndefinitely()
            status = "Applied: dark mode on, keep awake until stopped."
        case "Meeting Mode":
            setDND(true)
            setDesktopIcons(false)
            status = "Applied: DND on, desktop icons hidden."
        case "Focus Mode":
            setDND(true)
            awake?.stopAwake()
            status = "Applied: DND on."
        case "Restore Normal":
            setDND(false)
            setDesktopIcons(true)
            awake?.stopAwake()
            status = "Restored: DND off, desktop icons back, sleep allowed."
        default:
            status = "\(name) applied"
        }
    }
}

struct ContextProfilesView: View {
    @ObservedObject var module: ContextProfilesModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8) {
                Button("Coding Mode") { module.runProfile("Coding Mode") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Meeting Mode") { module.runProfile("Meeting Mode") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            FlowLayout(spacing: 8) {
                Button("Focus Mode") { module.runProfile("Focus Mode") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Restore Normal") { module.runProfile("Restore Normal") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if !module.status.isEmpty { Text(module.status).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

// MARK: Privacy monitor

@MainActor
final class PrivacyMonitorModule: Module, ObservableObject {
    let id = "privacy.monitor"
    let title = "Privacy Monitor"
    let symbol = "eye"
    let defaultPresets: Set<Preset> = [.power]
    var menuBarTitle: String { "" }
    @Published var connections: String = ""

    var view: AnyView { AnyView(PrivacyMonitorView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    func refresh() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.launchPath = "/usr/sbin/lsof"
            p.arguments = ["-i", "-n", "-P"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = Pipe()
            do { try p.run() } catch {
                DispatchQueue.main.async { self?.connections = "Could not run lsof: \(error.localizedDescription)" }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            let lines = text.split(separator: "\n").filter {
                $0.contains("ESTABLISHED") || $0.lowercased().contains("listen")
            }
            let summary = "Open connections: \(lines.count)\n" + lines.prefix(12).joined(separator: "\n")
            DispatchQueue.main.async { self?.connections = summary }
        }
    }
}

struct PrivacyMonitorView: View {
    @ObservedObject var module: PrivacyMonitorModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                Button("Refresh") { module.refresh() }.buttonStyle(.bordered).controlSize(.small)
            }
            NativeScroll(height: 150) {
                Text(module.connections.isEmpty ? "Loading..." : module.connections)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(8)
            }
            .frame(height: 150)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
        }
    }
}
