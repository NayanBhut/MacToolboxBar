import AppKit
import SwiftUI

enum MenuBarMode: String, CaseIterable {
    case both, stats, clock, iconOnly
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    var popover: NSPopover?
    var mainWindow: NSWindow?
    private let titleClock = WallClockTicker()

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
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
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resyncTitleClock), name: NSWorkspace.didWakeNotification, object: nil)

        let p = NSPopover()
        p.contentSize = NSSize(width: 520, height: 760)
        p.behavior = .transient
        p.contentViewController = NSHostingController(rootView: PanelView().environmentObject(MainActor.assumeIsolated { AppState.shared }))
        popover = p

        createMainWindow()
        PaletteHotkeyManager.shared.start()
    }

    func createMainWindow() {
        let w = NSWindow(contentRect: NSRect(x: 100, y: 40, width: 520, height: min(NSScreen.main?.visibleFrame.height ?? 900, 1000)),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        w.title = "Mac Toolbox"
        w.contentViewController = NSHostingController(rootView: PanelView().environmentObject(MainActor.assumeIsolated { AppState.shared }))
        w.minSize = NSSize(width: 520, height: 620)
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        mainWindow = w
    }

    private var openingPopover = false

    @MainActor func applicationDidBecomeActive(_ notification: Notification) {
        titleClock.resynchronize()
        // Clicking the status item activates the app to show the popover — that must
        // not also respawn the main window (which would steal focus and leak the old one).
        if !openingPopover, mainWindow?.isVisible != true {
            createMainWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { createMainWindow() }
        return true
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        titleClock.stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        AppState.shared.stopAll()
    }

    @objc func togglePopover() {
        guard let button = statusItem?.button, let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            openingPopover = true
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            Task { @MainActor in self.openingPopover = false }
        }
    }
}

@main
struct MacToolboxBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene {
        Settings { EmptyView() }
    }
}
