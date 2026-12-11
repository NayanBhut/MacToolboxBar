import Foundation
import SwiftUI

enum Preset: String, CaseIterable, Codable {
    case general
    case power
    case developer

    var title: String {
        switch self {
        case .general: return "General"
        case .power: return "Personal / Power user"
        case .developer: return "Developer"
        }
    }
}

struct Command: Identifiable {
    /// Stable identity built from content — a random UUID here would make every
    /// command-results render re-create the whole list.
    var id: String { title + "|" + keywords.joined(separator: "|") }
    let title: String
    let keywords: [String]
    let action: () -> Void
}

@MainActor
protocol Module: AnyObject {
    var info: String { get }
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    var defaultPresets: Set<Preset> { get }
    var menuBarTitle: String { get }
    var view: AnyView { get }
    func commands() -> [Command]
    func start()
    func stop()
    /// Must be a protocol requirement — members only provided by the extension
    /// dispatch statically through existentials and would ignore class overrides.
    var autoRefreshInterval: TimeInterval? { get }
    func autoRefreshTick()
}


extension Module {
    var info: String { "" }

    /// Compact modules render as half-width cards in a 2-column row.
    var prefersHalfWidth: Bool { compactModuleIDs.contains(id) }

    /// While the panel is open, cards that declare an interval silently
    /// re-check their data every N seconds (see AppDelegate heartbeat).
    /// nil = static card, never polled.
    var autoRefreshInterval: TimeInterval? { nil }

    /// Called on that interval; re-run the card's normal refresh path here.
    func autoRefreshTick() {}
}

/// Modules whose content works well at ~240pt wide sit two-per-row; the rest stay full-width.
let compactModuleIDs: Set<String> = [
    // Overview
    "menubar.clock", "quick.toggles", "system.awake", "timezones",
    // System
    "context.profiles", "window.manager", "system.privileged", "system.power", "system.focus", "battery.power",
    "menu.hider",
    // Network
    "network.ping", "automation", "version.switcher", "ssh.shortcuts", "plugins",
    // Cleanup
    "cleaner", "system.trash",
    // Tools
    "utils.screenshot", "utils.colorpicker", "utils.qr", "productivity.pomodoro", "launcher",
    "tools.password", "tools.units", "tools.scratchpad",
    // Dev
    "dev.encoding", "dev.settingsio"
]
