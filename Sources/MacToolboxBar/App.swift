import AppKit
import SwiftUI
import UserNotifications

enum MenuBarMode: String, CaseIterable {
    case both, stats, clock, iconOnly
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    var statusItem: NSStatusItem?
    var popover: NSPopover?
    private let titleClock = WallClockTicker()

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        // Cards start fully collapsed on every launch; choices made during
        // this session persist until the next launch clears them again.
        UserDefaults.standard.removeObject(forKey: "collapsedCards")

        AppIconOptions.shared.start()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item.button?.title = "🧰"
        item.button?.action = #selector(togglePopover)
        item.button?.target = self
        statusItem = item

        titleClock.start { [weak self] _ in self?.updateMenuBarTitle() }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(resyncTitleClock), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(resyncTitleClock), name: UserDefaults.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(longRunningTasksChanged), name: .longRunningTasksChanged, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resyncTitleClock), name: NSWorkspace.didWakeNotification, object: nil)

        let p = NSPopover()
        p.contentSize = NSSize(width: 520, height: 760)
        p.behavior = .transient
        p.delegate = self
        p.contentViewController = NSHostingController(rootView: PanelView().environmentObject(MainActor.assumeIsolated { AppState.shared }))
        popover = p

        PaletteHotkeyManager.shared.start()
        // Banners show even when the app is frontmost, and clicking a
        // Pomodoro completion alert brings the panel forward (see below).
        UNUserNotificationCenter.current().delegate = self
        startHeartbeat()

        // Launch with the quick panel visible — one panel total (status item ⇄ toggle).
        showPanel()
    }

    // MARK: - Auto-refresh heartbeat

    /// One low-cost timer keeps live cards (Disk space, Ports, Battery, Browser Tabs,
    /// Network) fresh while a panel window is actually visible; nothing is polled
    /// while the panel is closed.
    private var heartbeat: Timer?
    private var lastAutoTick: [String: Date] = [:]

    private func startHeartbeat() {
        guard heartbeat == nil else { return }
        let t = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.autoRefreshTickAll(force: false) }
        }
        RunLoop.main.add(t, forMode: .common)
        heartbeat = t
    }

    @MainActor func autoRefreshTickAll(force: Bool, categoryFilter: ((String) -> Bool)? = nil) {
        // Periodic and on-open refreshing are opt-in (Settings → Auto-refresh);
        // the ↻ header button always works because force=true bypasses the gate.
        if !force, !UserDefaults.standard.bool(forKey: "autoRefreshEnabled") { return }
        guard popover?.isShown == true else { return }
        let state = AppState.shared
        let now = Date()
        for module in state.enabledModules {
            guard let interval = module.autoRefreshInterval else { continue }
            if let categoryFilter, !categoryFilter(module.id) { continue }
            if !force {
                // First sighting after launch/open only seeds the baseline.
                // Ticking every due module at once (the old behaviour) fired
                // Disk `du`, Ports `lsof`, Network probes… in one burst the
                // moment the panel opened, and the resulting main-thread
                // completions made the open and the first clicks feel slow.
                guard let last = lastAutoTick[module.id] else {
                    lastAutoTick[module.id] = now
                    continue
                }
                guard now.timeIntervalSince(last) >= interval else { continue }
            }
            lastAutoTick[module.id] = now
            module.autoRefreshTick()
        }
    }

    func popoverDidShow(_ notification: Notification) {
        // Intentionally no refresh burst on open: the heartbeat seeds each
        // module's baseline on its first pass and then ticks it on its own
        // interval, so opening the panel never triggers a pile-up of shell
        // jobs (`du`, `lsof`, network probes) whose completions land on the
        // main thread while the user is trying to click around.
    }

    static func trace(_ line: String) {}

    @MainActor func applicationDidBecomeActive(_ notification: Notification) {
        titleClock.resynchronize()
        // Deliberately does NOT show the panel. Clicking the status item
        // activates the app before the button action fires, so showing the
        // popover here raced `togglePopover()`: the activation handler opened
        // it and the click's own toggle immediately closed it again — the
        // first click looked ignored and a second click was needed.
        // Showing is owned by the status-item action, the launch sequence,
        // and `applicationShouldHandleReopen` (Finder/Dock reopen).
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if popover?.isShown != true { showPanel() }
        return true
    }

    @MainActor private func showPanel() {
        guard let button = statusItem?.button, let popover, !popover.isShown else { return }
        // A transient popover shown while the app is inactive closes immediately —
        // activate first (only when needed; re-activating an active app adds
        // latency and can churn activation notifications), then anchor the
        // panel to the status item.
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    @MainActor func updateMenuBarTitle() {
        AppIconOptions.shared.refreshDock(at: Date())
        let state = AppState.shared
        let mode = MenuBarMode(rawValue: UserDefaults.standard.string(forKey: "menuBarMode") ?? "") ?? .both
        let enabledIds = Set(state.enabledModules.map { $0.id })

        var parts: [String] = []
        switch mode {
        case .iconOnly:
            break
        case .stats:
            if enabledIds.contains("system.stats"), let stats = state.statsModule {
                parts.append(stats.menuBarTitle)
            }
        case .clock:
            if enabledIds.contains("menubar.clock"),
               let clock = state.allModules.first(where: { $0.id == "menubar.clock" }) as? MenuBarClockModule {
                parts.append(clock.menuBarTitle)
            }
        case .both:
            parts = state.enabledModules.map { $0.menuBarTitle }.filter { !$0.isEmpty }
        }
        // A running Pomodoro is a live timer, so surface its countdown in
        // every mode except icon-only — even if the user picked Stats-only
        // or Clock-only for the title. Empty (idle/paused) titles are skipped,
        // and .both already includes it via the map above.
        if mode != .iconOnly,
           let pomodoro = state.enabledModules.compactMap({ $0 as? PomodoroModule }).first,
           pomodoro.running, !pomodoro.menuBarTitle.isEmpty,
           !parts.contains(pomodoro.menuBarTitle) {
            parts.append(pomodoro.menuBarTitle)
        }
        // Live indicator for long-running cleanup/tasks (see LongRunningTasks):
        // `⏳ Purging memory` etc. while work runs, gone when it finishes.
        let trackerTitle = LongRunningTasks.shared.menuBarTitle
        if mode != .iconOnly, !trackerTitle.isEmpty, !parts.contains(trackerTitle) {
            parts.append(trackerTitle)
        }
        let title = parts.isEmpty ? "🧰" : parts.joined(separator: "  ")
        if statusItem?.button?.title != title { statusItem?.button?.title = title }
        let binary = state.enabledModules.first { $0.id == "tools.binaryclock" } as? BinaryClockModule
        if let binary, binary.showInMenuBar {
            let reading = BinaryClockReading(date: Date(), use24Hour: binary.use24Hour)
            statusItem?.button?.image = reading.menuBarImage()
            statusItem?.button?.imagePosition = .imageLeading
            statusItem?.button?.setAccessibilityLabel("Mac Toolbox, binary clock \(reading.text)")
        } else {
            statusItem?.button?.image = nil
            statusItem?.button?.setAccessibilityLabel("Mac Toolbox")
        }
    }

    @objc private func resyncTitleClock(_ notification: Notification) {
        MenuBarClockModule.invalidateFormatters()
        titleClock.resynchronize()
    }

    @objc private func longRunningTasksChanged() {
        updateMenuBarTitle()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        titleClock.stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        AppState.shared.stopAll()
    }

    @objc func togglePopover() {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPanel()
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Show banners even when the app is frontmost (panel open) — otherwise
    /// macOS silently suppresses alerts for the active app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// Clicking a completion alert brings the quick panel forward.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { [weak self] in self?.showPanel() }
    }
}

@main
struct MacToolboxBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene {
        Settings { EmptyView() }
    }
}
