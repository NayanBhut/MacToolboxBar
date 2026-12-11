import AppKit
import ServiceManagement
import SwiftUI

struct MenuBarLabel: View {
    @ObservedObject var state: AppState

    var body: some View {
        if state.enabled.contains("system.stats"), let stats = state.statsModule {
            Text(stats.menuBarTitle)
        } else {
            Text("Tools")
        }
    }
}

let moduleInfo: [String: String] = [
    "system.stats": "Live CPU, RAM and network, trends, sampling controls and the app’s own resource use. Process CPU uses interval samples. Quit requests a graceful exit.",
    "quick.toggles": "One tap flips Dark Mode. Keep Awake here shares the same caffeinate session as the Keep Awake module.",
    "clipboard": "In-memory text history with confidential-copy filtering, app exclusions, pause, skip-next-copy and full previews.",
    "cleaner": "Purge Memory reclaims inactive RAM. It asks for your admin password first.",
    "cleaner.mole": "Dry Run previews what Mole would delete. Clean in Terminal opens Terminal for the real cleanup.",
    "dev.ports": "Processes listening on TCP ports. Hit Kill to stop one, Refresh to re-scan.",
    "dev.tools": "Pick a working folder, run a command, and read its output below.",
    "dev.cache": "Measure shows cache sizes. Clean deletes a cache folder — it gets recreated automatically.",
    "dev.encoding": "Type input, then transform it: Base64, SHA-256, UUID, timestamp or regex.",
    "screenshot.ocr": "Click Capture Selection, drag over any screen area, and its text appears below.",
    "productivity.pomodoro": "Choose minutes and seconds, Set Duration, then Start. Pause, reset or add five minutes to the current session.",
    "context.profiles": "Pick a mode to apply its quick set of actions.",
    "privacy.monitor": "Live list of open network connections. Hit Refresh to re-scan.",
    "calendar.next": "Your meetings for the next 24 hours. Refresh if stale — permission lives in System Settings → Privacy → Calendars.",
    "browser.tabs": "Browser process RAM and CPU, searchable tabs, optional browser-displayed tab memory through Accessibility, and connected JS heap.",
    "window.manager": "Needs Accessibility permission. Pick Left, Right or Full to tile the front window.",
    "system.privileged": "Flush DNS clears the Mac's domain-name cache — use it when a site changed address or won't resolve. Purge Memory frees inactive RAM. Both ask for your admin password (macOS dialog).",
    "disk.usage": "Free space per volume plus your biggest home folders — Reveal opens them in Finder.",
    "disk.topfolders": "Top 10 biggest subfolders of Home (or any folder you choose), rescanned automatically every hour. Standard home folders (Desktop, Documents, Downloads…) are skipped. Folders ≥ 1 GB get a BIG badge (≥ 10 GB: HUGE) and can be isolated with the Only-big filter. Reveal opens it in Finder, Scan Inside drills deeper, and Move to Trash sends it to Trash — recoverable until you empty Trash.",
    "battery.power": "Charge, source, health and cycle count. Hit Refresh to re-read.",
    "system.trash": "How much the Trash holds. Empty Trash deletes its contents for good.",
    "system.power": "Lock the screen, sleep the display, or restart / shut down your Mac.",
    "network.info": "Wi-Fi network, local and public IP — each row has a copy button.",
    "network.speed": "Runs macOS's networkQuality test and shows the result below.",
    "network.ping": "Type a hostname and hit Ping to check reachability (3 packets).",
    "apps.uninstall": "Review app and exact bundle-ID data paths, select what to move to Trash and restore the last operation.",
    "dev.brew": "Check outdated packages, list services, or run the upgrade in Terminal.",
    "system.awake": "Stops your Mac from sleeping — 15 minutes, 1 hour, or until you stop it.",
    "utils.screenshot": "Capture a region, window or full screen straight to the clipboard.",
    "utils.colorpicker": "Hit Pick, click any pixel, then copy its HEX or RGB value.",
    "utils.qr": "Turn text or clipboard contents into a QR code; Save PNG writes it to disk.",
    "system.focus": "Do Not Disturb status, camera-in-use check and shortcuts to Settings.",
    "menubar.clock": "Pick a clock format — it appears in the menu bar beside the stats.",
    "dev.json": "Format, minify or validate JSON from the clipboard or the editor above.",
    "dev.docker": "Docker Desktop must be running first. Lists your containers: use Start/Stop beside each one; Image Prune deletes unused images to free disk space.",
    "dev.git": "Lists every Git repo inside ~/Projects with its current branch. A dot means uncommitted changes; open this card after you finish work to see what still needs committing.",
    "tools.scratchpad": "A notepad that saves itself as you type — stored in Application Support.",
    "tools.password": "Pick length and character sets, Generate, then Copy. Nothing is stored.",
    "tools.units": "Convert length, weight, temperature, data size and speed.",
    "timezones": "Live clocks for your timezones — add any IANA id like Asia/Tokyo.",
    "tools.snippets": "Save text you reuse often; Copy puts it back on the clipboard.",
    "clipboard.files": "Shows files or images currently on the clipboard — copy a file in Finder, then Refresh.",
    "sw.update": "Asks Apple's servers for macOS updates (the first check is slow).",
    "agents.manager": "Your user Launch Agents. Disable renames the plist; undo anytime.",
    "system.deepclean": "Sizes and clears DerivedData, device support, iPhone backups, mail downloads, dead simulators.",
    "dev.settingsio": "Export your toolbox setup to JSON, or import the file here — applies and restarts.",
    "launcher": "Click the button, then pick any app, file or folder to open it.",
    "startup.largefiles": "Inspect launch-agent and daemon files, executable paths, hashes and signing metadata. Reports can be compared over time.",
    "menu.hider": "Opens menu bar settings so you can tidy up icons.",
    "automation": "Opens Automator to build or run automations.",
    "ai.quickactions": "Offline text cleanup and CSV / JSON transforms. Input and output stay in memory; copied results can be marked confidential.",
    "ai.sessions": "Every AI coding session on this Mac — OpenCode, Codex, Claude Code, Continue — newest first, with a filter box. Finder reveals its storage, Copy Resume Cmd puts the reopen command in your clipboard, and Delete removes it (Trash for file sessions; permanent via the OpenCode CLI).",
    "version.switcher": "Shows which Node, Python and Java versions are active.",
    "ssh.shortcuts": "Opens ~/.ssh/config so you can manage host shortcuts.",
    "plugins": "Reveals the Mac Toolbox app folder in Finder."
]

// MARK: - Panel sections

enum ModuleCategory: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case system = "System"
    case network = "Network"
    case cleanup = "Cleanup"
    case tools = "Tools"
    case dev = "Dev"

    var id: String { rawValue }
}

let moduleCategory: [String: ModuleCategory] = [
    // Overview
    "system.stats": .overview,
    "calendar.next": .overview,
    "menubar.clock": .overview,
    "quick.toggles": .overview,
    "system.awake": .overview,
    "timezones": .overview,
    // System
    "disk.usage": .system,
    "disk.topfolders": .system,
    "battery.power": .system,
    "system.power": .system,
    "system.focus": .system,
    "window.manager": .system,
    "context.profiles": .system,
    "system.privileged": .system,
    "menu.hider": .system,
    "startup.largefiles": .system,
    "sw.update": .system,
    "agents.manager": .system,
    // Network
    "network.info": .network,
    "network.speed": .network,
    "network.ping": .network,
    "browser.tabs": .network,
    "privacy.monitor": .network,
    "dev.ports": .network,
    // Cleanup
    "system.trash": .cleanup,
    "cleaner.mole": .cleanup,
    "cleaner": .cleanup,
    "apps.uninstall": .cleanup,
    "dev.cache": .cleanup,
    "system.deepclean": .cleanup,
    // Tools
    "clipboard": .tools,
    "screenshot.ocr": .tools,
    "utils.screenshot": .tools,
    "utils.colorpicker": .tools,
    "utils.qr": .tools,
    "productivity.pomodoro": .tools,
    "launcher": .tools,
    "ai.quickactions": .tools,
    "ai.sessions": .tools,
    "automation": .tools,
    "tools.scratchpad": .tools,
    "tools.password": .tools,
    "tools.units": .tools,
    "tools.snippets": .tools,
    "clipboard.files": .tools,
    // Dev
    "dev.tools": .dev,
    "dev.git": .dev,
    "dev.json": .dev,
    "dev.docker": .dev,
    "dev.brew": .dev,
    "dev.encoding": .dev,
    "version.switcher": .dev,
    "ssh.shortcuts": .dev,
    "plugins": .dev,
    "dev.settingsio": .dev
]

func category(for moduleID: String) -> ModuleCategory {
    if let cat = moduleCategory[moduleID] { return cat }
    if moduleID.hasPrefix("dev.") { return .dev }
    if moduleID.hasPrefix("system.") || moduleID.hasPrefix("menubar.") { return .system }
    if moduleID.hasPrefix("network.") { return .network }
    return .tools
}


// MARK: - Reusable card chrome

struct AppLogo: View {
    let size: CGFloat
    @ObservedObject private var iconOptions = AppIconOptions.shared

    var body: some View {
        Image(nsImage: iconOptions.preview(iconOptions.style) ?? ToolboxIconArtwork.image(.original))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityLabel("Mac Toolbox logo")
    }
}

struct ModuleBadge: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
    }
}

struct CardRow: Identifiable {
    let id: String
    let modules: [any Module]
    let stretchesFull: Bool
}

struct ModuleCard<Content: View>: View {
    let module: any Module
    @State private var showDetails = false
    let title: String
    let symbol: String
    let info: String
    var isFavorite: Bool = false
    var onToggleFavorite: (() -> Void)? = nil
    var onMoveEarlier: (() -> Void)? = nil
    var onMoveLater: (() -> Void)? = nil
    var isCollapsed: Bool = false
    var onToggleCollapsed: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ModuleBadge(symbol: symbol)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                if let onToggleFavorite {
                    Button(action: onToggleFavorite) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 11))
                            .foregroundStyle(isFavorite ? Color.yellow : Color.secondary.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                    .help(isFavorite ? "Remove from Overview favorites" : "Pin to Overview favorites")
                    .accessibilityLabel("\(isFavorite ? "Unfavorite" : "Favorite") \(title)")
                }
                if onMoveEarlier != nil || onMoveLater != nil {
                    HStack(spacing: 1) {
                        if let onMoveEarlier {
                            Button(action: onMoveEarlier) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help("Move this card earlier")
                            .accessibilityLabel("Move \(title) earlier")
                        }
                        if let onMoveLater {
                            Button(action: onMoveLater) {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help("Move this card later")
                            .accessibilityLabel("Move \(title) later")
                        }
                    }
                }
                if let onToggleCollapsed {
                    Button(action: onToggleCollapsed) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.8))
                            .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(isCollapsed ? "Expand \(title)" : "Collapse \(title)")
                    .accessibilityLabel("\(isCollapsed ? "Expand" : "Collapse") \(title)")
                }
                Button("Details") { showDetails = true }
                    .font(.system(size: 11))
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help("Detailed data for \(title)")
                    .accessibilityLabel("Detailed data for \(title)")
            }
            if !isCollapsed {
                if !info.isEmpty {
                    Text(info)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
        }
        .sheet(isPresented: $showDetails) { ToolDetailsView(module: module) }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

// MARK: - Main panel

struct PanelView: View {
    @EnvironmentObject var state: AppState
    @State private var selectedCategory: ModuleCategory = {
        if let raw = UserDefaults.standard.string(forKey: "panelCategory"),
           let cat = ModuleCategory(rawValue: raw) { return cat }
        return .overview
    }()
    /// Comma-joined module ids whose cards are collapsed (persisted via @AppStorage).
    @AppStorage("collapsedCards") private var collapsedCardsRaw: String = ""

    private var collapsedCardIDs: Set<String> {
        // Empty stored value = fresh launch: every card starts collapsed.
        // The first expand/collapse tap stores an explicit set which then
        // persists for the rest of this session (cleared on next launch).
        if collapsedCardsRaw.isEmpty {
            return Set(state.enabledModules.map(\.id))
        }
        return Set(collapsedCardsRaw.split(separator: ",").map(String.init))
    }

    private func toggleCollapsed(_ id: String) {
        var ids = collapsedCardIDs
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        collapsedCardsRaw = ids.sorted().joined(separator: ",")
    }

    var body: some View {
        Group {
            if !state.onboardingDone {
                OnboardingView()
            } else {
                panel
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)

            VStack(spacing: 0) {
                searchBar
                if !state.showSettings {
                    categoryBar
                        .padding(.top, 8)
                }
                if !state.commandQuery.isEmpty && !state.filteredCommands(state.commandQuery).isEmpty {
                    commandResults
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.6)

            if state.showSettings {
                SettingsView()
            } else {
                moduleList
            }

            Divider().opacity(0.6)
            footer
        }
        .frame(minWidth: 520, maxWidth: .infinity, minHeight: 580, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }

    private var header: some View {
        HStack(spacing: 10) {
            AppLogo(size: 30)
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)

            VStack(alignment: .leading, spacing: 1) {
                Text("Mac Toolbox")
                    .font(.system(size: 15, weight: .bold))
                Text(state.preset?.title ?? "Custom setup")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            headerButton("arrow.clockwise", help: "Refresh the cards on this screen") { refreshVisibleCards() }
            headerButton("gearshape.fill", help: "Settings") { state.showSettings.toggle() }
            headerButton("power", help: "Quit Mac Toolbox") { NSApplication.shared.terminate(nil) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    /// Manual refresh: re-checks the live cards (Disk, Ports, Network, Battery, Browser
    /// Tabs…) on the section you're looking at — nothing refreshes on its own otherwise.
    private func refreshVisibleCards() {
        let cat = selectedCategory
        (NSApp.delegate as? AppDelegate)?.autoRefreshTickAll(force: true, categoryFilter: { category(for: $0) == cat })
    }

    private func headerButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .help(help)
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Search modules & commands…", text: $state.commandQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !state.commandQuery.isEmpty {
                Button { state.commandQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var categoryBar: some View {
        Picker("Section", selection: $selectedCategory) {
            ForEach(ModuleCategory.allCases) { cat in
                Text(cat.rawValue).tag(cat)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .onChange(of: selectedCategory) { newValue in
            // @Published fires even when set to the same value, so only
            // clear a non-empty query — an unconditional write forced a
            // second full PanelView invalidation on every tab tap.
            if !state.commandQuery.isEmpty { state.commandQuery = "" }
            UserDefaults.standard.set(newValue.rawValue, forKey: "panelCategory")
        }
    }

    private var commandResults: some View {
        let matches = state.filteredCommands(state.commandQuery)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if matches.isEmpty {
                    Text("No matching commands")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(8)
                } else {
                    ForEach(matches) { cmd in
                        Button {
                            cmd.action()
                            state.commandQuery = ""
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Text(cmd.title)
                                    .font(.system(size: 12))
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(4)
        }
        .frame(height: min(180, CGFloat(matches.isEmpty ? 36 : matches.count * 34 + 8)))
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.8))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .padding(.top, 8)
    }

    private var queryTrimmed: String {
        state.commandQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleModules: [any Module] {
        let mods = state.orderedCards(state.enabledModules)
        guard queryTrimmed.isEmpty else {
            return mods.filter {
                $0.title.localizedCaseInsensitiveContains(queryTrimmed)
                    || (moduleInfo[$0.id] ?? $0.info).localizedCaseInsensitiveContains(queryTrimmed)
            }
        }
        // Favorites also stay in their home category so starring never hides a tool.
        let favorites = mods.filter { state.favorites.contains($0.id) }
        let categoryModules = mods.filter { category(for: $0.id) == selectedCategory }
        return selectedCategory == .overview
            ? favorites + categoryModules.filter { !state.favorites.contains($0.id) }
            : categoryModules
    }

    private var moduleList: some View {
        GeometryReader { geometry in
            // Computed once per layout pass and reused below; the computed
            // property re-sorts/filters on every access.
            let mods = visibleModules
            ScrollViewReader { proxy in
              ScrollView(.vertical, showsIndicators: true) {
                // LazyVStack, not VStack: an eager stack built and measured
                // EVERY card in the category on popover open and on every
                // tab switch, including cards far below the fold. Lazy
                // builds only (near-)visible rows, which is what made
                // opening the panel and switching tabs feel slow.
                LazyVStack(alignment: .leading, spacing: 10) {
                    Color.clear.frame(height: 0).id("category-top")
                    if mods.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "square.dashed")
                                .font(.system(size: 20))
                                .foregroundStyle(.tertiary)
                            Text(queryTrimmed.isEmpty
                                 ? "Nothing enabled in this section. Turn modules on from Settings."
                                 : "No module matches “\(queryTrimmed)”.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                    }
                    ForEach(ModuleCardLayout.rows(mods, availableWidth: max(0, geometry.size.width - 28))) { row in
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(0..<row.modules.count, id: \.self) { index in
                                ModuleCard(
                                    module: row.modules[index],
                                    title: row.modules[index].title,
                                    symbol: row.modules[index].symbol,
                                    info: moduleInfo[row.modules[index].id] ?? row.modules[index].info,
                                    isFavorite: state.favorites.contains(row.modules[index].id),
                                    onToggleFavorite: { state.toggleFavorite(row.modules[index].id) },
                                    onMoveEarlier: {
                                        state.moveCard(row.modules[index].id, by: -1, visible: mods)
                                    },
                                    onMoveLater: {
                                        state.moveCard(row.modules[index].id, by: +1, visible: mods)
                                    },
                                    isCollapsed: collapsedCardIDs.contains(row.modules[index].id),
                                    onToggleCollapsed: {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            toggleCollapsed(row.modules[index].id)
                                        }
                                    }
                                ) {
                                    row.modules[index].view
                                }
                                .frame(maxWidth: .infinity)
                            }
                            if !row.stretchesFull, row.modules.count == 1 {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            }
                        }
                    }
                }
                .frame(width: max(0, geometry.size.width - 28), alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
              }
              .onChange(of: selectedCategory) { _ in
                  proxy.scrollTo("category-top", anchor: .top)
              }
            }
        }
        .frame(minHeight: 0, idealHeight: 520, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Button {
                state.showSettings.toggle()
            } label: {
                Label(state.showSettings ? "Done" : "Settings",
                      systemImage: state.showSettings ? "checkmark.circle" : "gearshape")
            }
            Spacer()
            Text("⌘⇧Space")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                )
                .foregroundStyle(.secondary)
                .help("Global shortcut for the command palette")
            Spacer()
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                AppLogo(size: 56)
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)

                Text("Welcome to Mac Toolbox")
                    .font(.system(size: 17, weight: .bold))
                Text("Pick a starting preset — you can fine-tune modules later.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                ForEach(Preset.allCases, id: \.self) { preset in
                    Button {
                        state.applyPreset(preset)
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: preset.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.title)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(preset.description)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(22)
        .frame(minWidth: 520, maxWidth: .infinity)
        .background(.regularMaterial)
    }
}

extension Preset {
    var symbol: String {
        switch self {
        case .general: return "person.fill"
        case .power: return "bolt.fill"
        case .developer: return "hammer.fill"
        }
    }

    var description: String {
        switch self {
        case .general: return "Stats, toggles, clipboard, cleaner, calendar and more."
        case .power: return "Everything general plus window management, launcher, startup tools and privacy."
        case .developer: return "System stats, ports, Docker/Git, caches, encoders and dev utilities."
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var query = ""
    @State private var launchStatus: SMAppService.Status = SMAppService.mainApp.status
    @State private var launchError = ""
    @State private var menuBarMode: MenuBarMode = {
        MenuBarMode(rawValue: UserDefaults.standard.string(forKey: "menuBarMode") ?? "") ?? .both
    }()

    private var launchOn: Bool { launchStatus == .enabled || launchStatus == .requiresApproval }

    private var shownModules: [any Module] {
        query.isEmpty ? state.allModules : state.allModules.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private func toggleChip(_ module: any Module) -> some View {
        HStack(spacing: 6) {
            Image(systemName: module.symbol)
                .font(.system(size: 10))
                .frame(width: 14)
                .foregroundStyle(.secondary)
            Text(module.title)
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { state.enabled.contains(module.id) },
                set: { state.toggle(module.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("General")
                        .font(.system(size: 13, weight: .semibold))
                    Toggle("Launch at Login", isOn: Binding(
                        get: { launchOn },
                        set: { on in
                            do {
                                if on {
                                    try SMAppService.mainApp.register()
                                } else {
                                    try SMAppService.mainApp.unregister()
                                }
                                launchError = ""
                            } catch {
                                launchError = "Could not update: \(error.localizedDescription)"
                            }
                            launchStatus = SMAppService.mainApp.status
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))

                    if launchStatus == .requiresApproval {
                        HStack(spacing: 6) {
                            Text("Approval pending — allow it in System Settings → Login Items.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Button("Open") { SMAppService.openSystemSettingsLoginItems() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    if !launchError.isEmpty {
                        Text(launchError).font(.system(size: 10.5)).foregroundStyle(.red)
                    }

                    Toggle("Auto-refresh live cards while panel is open", isOn: Binding(
                        get: { UserDefaults.standard.bool(forKey: "autoRefreshEnabled") },
                        set: { UserDefaults.standard.set($0, forKey: "autoRefreshEnabled") }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    Text("Off: Disk, Ports, Network… update only via the ↻ button. On: they re-check every few seconds while the panel is open.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Text("Menu bar shows")
                            .font(.system(size: 11.5))
                        Picker("", selection: $menuBarMode) {
                            Text("Stats + Clock").tag(MenuBarMode.both)
                            Text("Stats").tag(MenuBarMode.stats)
                            Text("Clock").tag(MenuBarMode.clock)
                            Text("Icon").tag(MenuBarMode.iconOnly)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: menuBarMode) { newValue in
                            UserDefaults.standard.set(newValue.rawValue, forKey: "menuBarMode")
                        }
                    }
                    AppIconOptionsView().padding(.top, 8)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Modules")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Turn individual tools on or off. Changes apply immediately.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    TextField("Filter modules…", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Text("\(shownModules.count)/\(state.allModules.count)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12)], alignment: .leading, spacing: 8) {
                    ForEach(shownModules, id: \.id) { module in
                        toggleChip(module)
                    }
                }
            }
            .padding(14)
        }
    }
}
