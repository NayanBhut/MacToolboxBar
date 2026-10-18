// Native binary-clock and stopwatch implementation for Mac Toolbox.
// The original palette attribution is in ThirdPartyNotices (MIT).
import AppKit
import SwiftUI

struct BinaryClockReading: Equatable {
    let hour: Int
    let minute: Int
    let second: Int
    let period: String
    var digits: [Int] { [hour / 10, hour % 10, minute / 10, minute % 10, second / 10, second % 10] }
    var text: String { String(format: "%02d:%02d:%02d", hour, minute, second) + (period.isEmpty ? "" : " " + period) }
    static let weights = [8, 4, 2, 1]
    static func isLit(_ digit: Int, weight: Int) -> Bool { digit & weight != 0 }
    init(date: Date, use24Hour: Bool, calendar: Calendar = .autoupdatingCurrent) {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hours = parts.hour ?? 0
        hour = use24Hour ? hours : (hours % 12 == 0 ? 12 : hours % 12)
        minute = parts.minute ?? 0; second = parts.second ?? 0
        period = use24Hour ? "" : (hours < 12 ? "AM" : "PM")
    }

    @MainActor func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 30, height: 18), flipped: false) { _ in
            for (column, digit) in digits.enumerated() {
                for (row, weight) in Self.weights.enumerated() {
                    let rect = NSRect(x: 1 + Double(column) * 4.5 + Double(column / 2), y: 13 - Double(row) * 4, width: 2.8, height: 2.8)
                    let path = NSBezierPath(roundedRect: rect, xRadius: 0.5, yRadius: 0.5)
                    if Self.isLit(digit, weight: weight) {
                        NSColor.black.setFill(); path.fill()
                    } else {
                        NSColor.black.withAlphaComponent(0.28).setStroke(); path.lineWidth = 0.5; path.stroke()
                    }
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Binary clock, \(text)"
        return image
    }
}

/// Elapsed time comes from a monotonic clock, not a count of timer callbacks.
/// ContinuousClock includes system sleep and is independent of wall-clock edits.
struct BinaryStopwatch {
    private var accumulated: Duration = .zero
    private var startedAt: ContinuousClock.Instant?
    var isRunning: Bool { startedAt != nil }
    func elapsed(at now: ContinuousClock.Instant = .now) -> Duration {
        accumulated + (startedAt.map { $0.duration(to: now) } ?? .zero)
    }
    mutating func resume(at now: ContinuousClock.Instant = .now) {
        guard startedAt == nil else { return }; startedAt = now
    }
    mutating func pause(at now: ContinuousClock.Instant = .now) {
        accumulated = elapsed(at: now); startedAt = nil
    }
    mutating func reset(at now: ContinuousClock.Instant = .now) {
        accumulated = .zero
        if isRunning { startedAt = now }
    }
    static func text(_ duration: Duration) -> String {
        let seconds = max(0, duration.components.seconds)
        return String(format: "%02lld:%02lld:%02lld", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }
}

@MainActor
final class BinaryClockModule: NSObject, Module, ObservableObject {
    let id = "tools.binaryclock"
    let title = "Binary Clock"
    let symbol = "clock.fill"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    let info = "Your desktop binary clock, integrated with synchronized timing, palette choices, an optional menu bar display and a stopwatch."
    var menuBarTitle: String { "" }
    var view: AnyView { AnyView(BinaryClockToolView(module: self)) }
    private let defaults: UserDefaults
    @Published var use24Hour: Bool { didSet { defaults.set(use24Hour, forKey: "binaryClock24Hour") } }
    @Published var colorName: String { didSet { defaults.set(colorName, forKey: "binaryClockColor") } }
    @Published var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: "binaryClockMenuBar") } }
    @Published var keepOnTop: Bool {
        didSet {
            defaults.set(keepOnTop, forKey: "binaryClockOnTop")
            desktopPanel?.level = keepOnTop ? .floating : .normal
        }
    }
    @Published private(set) var date = Date()
    @Published private(set) var stopwatch = BinaryStopwatch()
    @Published private(set) var desktopVisible = false
    private(set) var desktopPanel: NSPanel?
    private let ticker = WallClockTicker()
    private var enabled = false
    private var visibleViews: Set<UUID> = []
    var reading: BinaryClockReading { BinaryClockReading(date: date, use24Hour: use24Hour) }
    var stopwatchText: String { BinaryStopwatch.text(stopwatch.elapsed()) }
    var nextTick: Date? { ticker.nextFireDate }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        use24Hour = defaults.bool(forKey: "binaryClock24Hour")
        let storedColor = defaults.string(forKey: "binaryClockColor") ?? "Text"
        colorName = BinaryClockPalette.names.contains(storedColor) ? storedColor : "Text"
        showInMenuBar = defaults.bool(forKey: "binaryClockMenuBar")
        keepOnTop = defaults.bool(forKey: "binaryClockOnTop")
        super.init()
    }
    func commands() -> [Command] {
        [Command(title: "Show Binary Clock on Desktop", keywords: ["binary", "clock", "desktop", "widget"]) { [weak self] in self?.showDesktop() },
         Command(title: "Hide Desktop Binary Clock", keywords: ["binary", "clock", "hide"]) { [weak self] in self?.hideDesktop() }]
    }
    func start() {
        guard !enabled else { return }; enabled = true
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(resynchronize), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resynchronize), name: NSWorkspace.didWakeNotification, object: nil)
        refreshTicking()
    }
    func stop() {
        enabled = false
        stopwatch.pause()
        hideDesktop()
        ticker.stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    func setVisible(_ token: UUID, _ visible: Bool) {
        if visible { visibleViews.insert(token) } else { visibleViews.remove(token) }
        refreshTicking()
    }
    private func refreshTicking() {
        if enabled && (!visibleViews.isEmpty || desktopVisible || stopwatch.isRunning) {
            if ticker.nextFireDate == nil { ticker.start { [weak self] in self?.date = $0 } }
        } else { ticker.stop() }
    }
    @objc func resynchronize() {
        date = Date()
        ticker.resynchronize()
    }
    func toggleStopwatch() {
        guard enabled else { return }
        if stopwatch.isRunning { stopwatch.pause() } else { stopwatch.resume() }
        date = Date(); refreshTicking()
    }
    func resetStopwatch() { stopwatch.reset(); date = Date() }
    func showDesktop() {
        guard enabled else { return }
        if let desktopPanel { desktopPanel.makeKeyAndOrderFront(nil); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 184), styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Binary Clock"
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.level = keepOnTop ? .floating : .normal
        panel.contentViewController = NSHostingController(rootView: BinaryClockDesktopView(module: self))
        panel.center()
        panel.setFrameAutosaveName("MacToolboxBinaryClockCompact")
        panel.delegate = self
        desktopPanel = panel; desktopVisible = true
        refreshTicking()
        panel.makeKeyAndOrderFront(nil)
    }
    func hideDesktop() {
        let panel = desktopPanel
        desktopPanel = nil; desktopVisible = false
        panel?.delegate = nil; panel?.close()
        refreshTicking()
    }
}

extension BinaryClockModule: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === desktopPanel else { return }
        desktopPanel = nil; desktopVisible = false
        refreshTicking()
    }
}

struct BinaryClockBoard: View {
    let reading: BinaryClockReading
    let color: Color
    var body: some View {
        VStack(spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 3) {
                    ForEach(BinaryClockReading.weights, id: \.self) { weight in
                        Text("\(weight)").font(.system(size: 9, design: .monospaced)).frame(width: 10, height: 13)
                    }
                }.padding(.top, 15).foregroundStyle(.secondary)
                ForEach(0..<3) { pair in
                    VStack(spacing: 3) {
                        Text(["H", "M", "S"][pair]).font(.system(size: 9)).foregroundStyle(.secondary).frame(height: 12)
                        HStack(spacing: 3) {
                            ForEach(0..<2) { offset in
                                let digit = reading.digits[pair * 2 + offset]
                                VStack(spacing: 3) {
                                    ForEach(BinaryClockReading.weights, id: \.self) { weight in
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(BinaryClockReading.isLit(digit, weight: weight) ? color : color.opacity(0.05))
                                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(color.opacity(0.4), lineWidth: 1))
                                            .frame(width: 13, height: 13)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Text(reading.text).font(.system(size: 13, weight: .semibold, design: .monospaced)).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(6)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Binary clock")
        .accessibilityValue(reading.text)
    }
}

struct BinaryStopwatchView: View {
    @ObservedObject var module: BinaryClockModule
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(module.stopwatchText).font(.system(size: compact ? 19 : 23, weight: .medium, design: .monospaced)).monospacedDigit()
                .accessibilityLabel("Stopwatch elapsed time").accessibilityValue(module.stopwatchText)
            FlowLayout {
                Button(module.stopwatch.isRunning ? (compact ? "Pause" : "Pause Stopwatch") : (compact ? "Start" : "Start Stopwatch")) { module.toggleStopwatch() }
                Button(compact ? "Reset" : "Reset Stopwatch") { module.resetStopwatch() }
            }.buttonStyle(.bordered)
        }
    }
}

struct BinaryClockToolView: View {
    @ObservedObject var module: BinaryClockModule
    @State private var visibilityToken = UUID()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BinaryClockBoard(reading: module.reading, color: BinaryClockPalette.color(module.colorName))
            Text("Each column is one decimal digit. Add its lit row values (8, 4, 2, 1) to read it. The six columns read HH:MM:SS.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Use 24-hour time", isOn: $module.use24Hour)
            Picker("Clock color", selection: $module.colorName) {
                ForEach(BinaryClockPalette.names, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu)
            Toggle("Show binary clock in menu bar", isOn: $module.showInMenuBar)
            Toggle("Keep desktop clock above other windows", isOn: $module.keepOnTop)
            Button(module.desktopVisible ? "Hide Desktop Clock" : "Show Desktop Clock") {
                if module.desktopVisible { module.hideDesktop() } else { module.showDesktop() }
            }.buttonStyle(.bordered)
            DisclosureGroup("Stopwatch") {
                BinaryStopwatchView(module: module).padding(.top, 8)
                Text("Includes time while this Mac sleeps. Session only; disabling the tool pauses it.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup("Dock & Finder app icon options") {
                AppIconOptionsView().padding(.top, 8)
            }
            Text("Inspired by Desktop Binary Clock · original palette: Kai Azim / Nayan Bhut · MIT")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { module.setVisible(visibilityToken, true) }
        .onDisappear { module.setVisible(visibilityToken, false) }
    }
}

struct BinaryClockDesktopView: View {
    @ObservedObject var module: BinaryClockModule
    @State private var showStopwatch = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Display", selection: $showStopwatch) {
                Text("Clock").tag(false)
                Text("Stopwatch").tag(true)
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
            if showStopwatch { BinaryStopwatchView(module: module, compact: true) }
            else { BinaryClockBoard(reading: module.reading, color: BinaryClockPalette.color(module.colorName)) }
            Spacer(minLength: 0)
            HStack {
                Text("Drag title to move").font(.system(size: 9)).foregroundStyle(.secondary)
                Spacer()
                Button("Hide") { module.hideDesktop() }.controlSize(.mini)
            }
        }.padding(8).frame(width: 200, height: 184)
    }
}
