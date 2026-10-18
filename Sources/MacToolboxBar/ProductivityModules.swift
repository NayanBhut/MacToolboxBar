import AppKit
import Foundation
import SwiftUI

// MARK: - Focus & privacy indicators

@MainActor
final class FocusModule: Module, ObservableObject {
    let id = "system.focus"
    let title = "Focus & Privacy"
    let symbol = "moon.fill"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var dnd: String = "…"
    @Published var camera: String = "…"
    @Published var status: String = ""

    var view: AnyView { AnyView(FocusView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    func refresh() {
        ShellRunner.run("defaults -currentHost read com.apple.notificationcenterui doNotDisturb 2>/dev/null") { [weak self] out in
            guard let self else { return }
            let value = out.trimmingCharacters(in: .whitespacesAndNewlines)
            if value == "1" { self.dnd = "On" }
            else if value == "0" { self.dnd = "Off" }
            else { self.dnd = "Unknown (newer macOS hides this)" }
        }
        ShellRunner.run("lsof -n 2>/dev/null | grep -i -E 'AppleCamera|VDC.plugin' | awk '{print $1}' | sort -u | head -5") { [weak self] out in
            guard let self else { return }
            let procs = out.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            self.camera = procs.isEmpty ? "Not in use" : procs.joined(separator: ", ")
        }
    }

    func openFocusSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct FocusView: View {
    @ObservedObject var module: FocusModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                statBox("Do Not Disturb", module.dnd)
                statBox("Camera in use", module.camera)
            }
            VStack(spacing: 7) {
                Button("Open Focus Settings") { module.openFocusSettings() }
                    .frame(maxWidth: .infinity)
                Button("Open Privacy Settings") { module.openPrivacySettings() }
                    .frame(maxWidth: .infinity)
                Button("Re-check status") { module.refresh() }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func statBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

// MARK: - Menu bar clock

@MainActor
final class MenuBarClockModule: Module, ObservableObject {
    let id = "menubar.clock"
    let title = "Menu Bar Clock"
    let symbol = "clock"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]

    static let formats: [(label: String, pattern: String)] = [
        ("21:45", "HH:mm"),
        ("21:45:30", "HH:mm:ss"),
        ("Fri 21:45", "EEE HH:mm"),
        ("Fri 16 Oct", "EEE d MMM")
    ]

    @Published var formatIndex: Int {
        didSet { defaults.set(formatIndex, forKey: "clockFormatIndex") }
    }
    private let defaults: UserDefaults

    private static var formatterCache: [String: DateFormatter] = [:]
    static func invalidateFormatters() { formatterCache = [:] }

    var menuBarTitle: String {
        text(at: Date())
    }
    func text(at date: Date) -> String {
        let pattern = Self.formats[max(0, min(formatIndex, Self.formats.count - 1))].pattern
        let formatter: DateFormatter
        if let cached = Self.formatterCache[pattern] {
            formatter = cached
        } else {
            formatter = DateFormatter()
            formatter.timeZone = .autoupdatingCurrent
            formatter.locale = .autoupdatingCurrent
            formatter.dateFormat = pattern
            Self.formatterCache[pattern] = formatter
        }
        return formatter.string(from: date)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        formatIndex = defaults.integer(forKey: "clockFormatIndex")
    }

    var view: AnyView { AnyView(MenuBarClockView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}
}

struct MenuBarClockView: View {
    @ObservedObject var module: MenuBarClockModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The clock appears in your menu bar next to the system stats.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Picker("Format", selection: $module.formatIndex) {
                ForEach(Array(MenuBarClockModule.formats.enumerated()), id: \.offset) { index, item in
                    Text(item.label).tag(index)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            TimelineView(.periodic(from: ClockBoundary.next(after: Date()), by: 1)) { context in
                HStack {
                    Text("Preview:").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(module.text(at: context.date))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
            }
        }
    }
}
