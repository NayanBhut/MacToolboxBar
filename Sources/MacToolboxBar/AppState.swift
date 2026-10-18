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
    private let defaults: UserDefaults
    private var runningModuleIDs: Set<String> = []

    init(defaults: UserDefaults = .standard, modules: [any Module]? = nil) {
        self.defaults = defaults
        self.onboardingDone = defaults.bool(forKey: onboardingKey)
        if let raw = defaults.string(forKey: presetKey),
           let p = Preset(rawValue: raw) { self.preset = p } else { self.preset = nil }

        let mods = modules ?? Modules.all()
        self.allModules = mods
        self.statsModule = mods.first { $0.id == "system.stats" } as? SystemStatsModule

        if let ids = defaults.stringArray(forKey: enabledKey) {
            self.enabled = Set(ids)
        } else {
            self.enabled = []
        }
        if let ids = defaults.stringArray(forKey: disabledKey) {
            self.disabled = Set(ids)
        } else {
            self.disabled = []
        }
        if let ids = defaults.stringArray(forKey: favoritesKey) {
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
        defaults.set(Array(favorites), forKey: favoritesKey)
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
        defaults.set(Array(enabled), forKey: enabledKey)
        defaults.set(Array(disabled), forKey: disabledKey)
        defaults.set(preset?.rawValue, forKey: presetKey)
        defaults.set(onboardingDone, forKey: onboardingKey)
    }

    private func syncModules() {
        for m in allModules {
            if enabled.contains(m.id), runningModuleIDs.insert(m.id).inserted { m.start() }
            else if !enabled.contains(m.id), runningModuleIDs.remove(m.id) != nil { m.stop() }
        }
    }
    func stopAll() {
        for module in allModules where runningModuleIDs.contains(module.id) { module.stop() }
        runningModuleIDs = []
    }
}
