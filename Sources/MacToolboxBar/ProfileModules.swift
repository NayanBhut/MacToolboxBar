import AppKit
import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class PomodoroModule: Module, ObservableObject {
    let id = "productivity.pomodoro"
    let title = "Pomodoro & Tasks"
    let symbol = "timer"
    let defaultPresets: Set<Preset> = [.general, .power]
    /// Live countdown shown in the menu bar while a session runs (macOS has
    /// no iOS Live Activities, so the menu bar is the live surface here).
    /// Empty when idle/paused, so it never clutters the title otherwise.
    var menuBarTitle: String {
        guard running else { return "" }
        let s = countdown.secondsLeft()
        if s >= 3600 { return String(format: "🍅 %d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
        return String(format: "🍅 %02d:%02d", s / 60, s % 60)
    }
    /// Local notification when the session finishes. Persisted, defaults on.
    @Published var notifyOnComplete: Bool {
        didSet {
            defaults.set(notifyOnComplete, forKey: "pomodoro.notifyOnComplete")
            if notifyOnComplete {
                if running { ensureNotificationAuthorization(); scheduleCompletionNotification() }
            } else {
                cancelCompletionNotification()
            }
        }
    }
    private static let completionNotificationID = "productivity.pomodoro.complete"

    @Published private(set) var secondsLeft: Int
    @Published private(set) var running = false
    @Published var durationMinutes: String
    @Published var durationSeconds: String
    @Published private(set) var durationStatus = "Set your duration, then Start. Set Duration resets the timer."
    private(set) var configuredSeconds: Int
    private let defaults: UserDefaults
    private var countdown: PomodoroCountdown
    @Published var tasks: [String] = ["Sample task"]
    @Published var newTask: String = ""
    private var timer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.object(forKey: "pomodoro.durationSeconds") as? Int ?? 1500
        let seconds = (1...86400).contains(stored) ? stored : 1500
        configuredSeconds = seconds; secondsLeft = seconds
        notifyOnComplete = defaults.object(forKey: "pomodoro.notifyOnComplete") as? Bool ?? true
        durationMinutes = String(seconds / 60); durationSeconds = String(seconds % 60)
        countdown = PomodoroCountdown(seconds: seconds)
    }

    var view: AnyView { AnyView(PomodoroView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() { pause() }

    func setDuration() {
        guard let minutes = Int(durationMinutes.trimmingCharacters(in: .whitespacesAndNewlines)),
              let seconds = Int(durationSeconds.trimmingCharacters(in: .whitespacesAndNewlines)),
              (0...1440).contains(minutes), (0...59).contains(seconds),
              (1...86400).contains(minutes * 60 + seconds) else {
            durationStatus = "Enter a duration from 1 second to 24 hours, with seconds between 0 and 59."
            return
        }
        configuredSeconds = minutes * 60 + seconds
        defaults.set(configuredSeconds, forKey: "pomodoro.durationSeconds")
        reset()
        durationStatus = "Duration set to \(minutes)m \(seconds)s. Ready to start."
    }

    func startTimer() {
        guard !running else { return }
        if countdown.secondsLeft() == 0 { countdown.reset(seconds: configuredSeconds) }
        countdown.resume(); secondsLeft = countdown.secondsLeft()
        running = true
        durationStatus = "Running. +5 min extends this session."
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCountdown() }
        }
        timer.tolerance = 0.02
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
        ensureNotificationAuthorization()
        scheduleCompletionNotification()
    }
    func refreshCountdown() {
        let left = countdown.secondsLeft()
        if secondsLeft != left { secondsLeft = left }
        if left == 0 && running {
            // Don't cancel the pending notification here: this 0.2s tick can
            // run a fraction before the scheduled trigger fires, and
            // cancelling would swallow the very alert the user is waiting for.
            pause(cancelNotification: false); durationStatus = "Session complete."
        }
    }
    func pause(cancelNotification: Bool = true) {
        if running { durationStatus = "Paused." }
        countdown.pause(); secondsLeft = countdown.secondsLeft()
        timer?.invalidate(); timer = nil; running = false
        if cancelNotification { cancelCompletionNotification() }
    }
    func reset() {
        pause(); countdown.reset(seconds: configuredSeconds); secondsLeft = configuredSeconds
        durationStatus = "Reset to your selected duration."
    }
    func addFiveMinutes() {
        countdown.add(seconds: 300); secondsLeft = countdown.secondsLeft()
        durationStatus = running ? "Session extended (up to 24 hours). Running." : "Session extended (up to 24 hours). Ready to start."
        if running { scheduleCompletionNotification() }
    }

    // MARK: - Completion notification

    /// UNUserNotificationCenter only makes sense inside a real app bundle;
    /// this guard keeps unit tests (no .app host) from touching it.
    private var inAppBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    private func ensureNotificationAuthorization() {
        guard inAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard !granted else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.running else { return }
                    self.durationStatus = "Running — notifications are off. Allow them in System Settings → Notifications to hear when your session ends."
                }
            }
        }
    }

    /// Schedules (or replaces) the completion alert at the current deadline.
    /// The system fires it even if the panel is closed or the app is busy.
    private func scheduleCompletionNotification() {
        guard inAppBundle, notifyOnComplete else { return }
        let left = countdown.secondsLeft()
        guard left > 0 else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.completionNotificationID])
        let content = UNMutableNotificationContent()
        content.title = "Pomodoro finished 🍅"
        content.body = "Your \(configuredSeconds / 60)m \(configuredSeconds % 60)s session is complete. Take a break."
        content.sound = .default
        content.categoryIdentifier = "POMODORO_COMPLETE"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(left), repeats: false)
        let request = UNNotificationRequest(identifier: Self.completionNotificationID, content: content, trigger: trigger)
        center.add(request) { _ in }
    }

    private func cancelCompletionNotification() {
        guard inAppBundle else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.completionNotificationID])
    }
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
            FlowLayout {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Minutes").font(.caption2)
                    TextField("Minutes", text: $module.durationMinutes).frame(width: 64)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Seconds").font(.caption2)
                    TextField("Seconds", text: $module.durationSeconds).frame(width: 64)
                }
                Button("Set Duration") { module.setDuration() }
            }.textFieldStyle(.roundedBorder)
            FlowLayout {
                Button(module.running ? "Running" : "Start") { module.startTimer() }.disabled(module.running)
                Button("Pause") { module.pause() }.disabled(!module.running)
                Button("Reset") { module.reset() }
                Button("+5 min") { module.addFiveMinutes() }
            }
            .buttonStyle(.bordered)
            Toggle("Notify when the session finishes", isOn: $module.notifyOnComplete)
                .font(.caption)
            Text(module.durationStatus).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
