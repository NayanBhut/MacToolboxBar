import Combine
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var onboardingDone: Bool
    @Published var preset: Preset?
    @Published var enabled: Set<String>
    @Published var favorites: Set<String>
    private var disabled: Set<String>
    @Published var commandQuery: String = ""
    @Published var showSettings: Bool = false

    let allModules: [any Module]
    let statsModule: SystemStatsModule?

    private let enabledKey = "enabledModules"
    private let disabledKey = "disabledModules"
    private let favoritesKey = "favoriteModules"
    private let presetKey = "selectedPreset"
    private let onboardingKey = "onboardingDone"

    init() {
        self.onboardingDone = UserDefaults.standard.bool(forKey: onboardingKey)
        if let raw = UserDefaults.standard.string(forKey: presetKey),
           let p = Preset(rawValue: raw) { self.preset = p } else { self.preset = nil }

        let mods = Modules.all()
        self.allModules = mods
        self.statsModule = mods.first { $0.id == "system.stats" } as? SystemStatsModule

        if let ids = UserDefaults.standard.stringArray(forKey: enabledKey) {
            self.enabled = Set(ids)
        } else {
            self.enabled = []
        }
        if let ids = UserDefaults.standard.stringArray(forKey: disabledKey) {
            self.disabled = Set(ids)
        } else {
            self.disabled = []
        }
        if let ids = UserDefaults.standard.stringArray(forKey: favoritesKey) {
            self.favorites = Set(ids)
        } else {
            self.favorites = []
        }

        if onboardingDone, let p = preset {
            for m in mods where m.defaultPresets.contains(p) && !disabled.contains(m.id) {
                enabled.insert(m.id)
            }
        }
        persist()
        syncModules()
        
    }

    func applyPreset(_ p: Preset) {
        preset = p
        onboardingDone = true
        enabled = Set(allModules.filter { $0.defaultPresets.contains(p) }.map { $0.id })
        persist()
        syncModules()
    }

    func toggle(_ id: String, _ value: Bool) {
        if value { enabled.insert(id); disabled.remove(id) }
        else { enabled.remove(id); disabled.insert(id) }
        persist()
        syncModules()
    }

    func toggleFavorite(_ id: String) {
        if favorites.contains(id) {
            favorites.remove(id)
        } else {
            favorites.insert(id)
        }
        UserDefaults.standard.set(Array(favorites), forKey: favoritesKey)
    }

    var enabledModules: [any Module] {
        allModules.filter { enabled.contains($0.id) }
    }

    var allCommands: [Command] {
        enabledModules.flatMap { $0.commands() }
    }

    func filteredCommands(_ query: String) -> [Command] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allCommands }
        return allCommands.filter { cmd in
            cmd.title.lowercased().contains(q) || cmd.keywords.contains { $0.lowercased().contains(q) }
        }
    }

    private func persist() {
        UserDefaults.standard.set(Array(enabled), forKey: enabledKey)
        UserDefaults.standard.set(Array(disabled), forKey: disabledKey)
        UserDefaults.standard.set(preset?.rawValue, forKey: presetKey)
        UserDefaults.standard.set(onboardingDone, forKey: onboardingKey)
    }

    private func syncModules() {
        for m in allModules {
            if enabled.contains(m.id) { m.start() } else { m.stop() }
        }
    }
}
