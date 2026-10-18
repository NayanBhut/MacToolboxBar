import AppKit
import Foundation
import SwiftUI

// MARK: - Disk & Storage

// MARK: - Disk & Storage

struct DiskVolume: Identifiable {
    let id: String
    let name: String
    let free: UInt64
    let total: UInt64
    var used: UInt64 { total > free ? total - free : 0 }
    var usedPercent: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

struct HomeFolder: Identifiable {
    let id: String
    let name: String
    let path: String
    let bytes: UInt64
}

@MainActor
final class DiskUsageModule: Module, ObservableObject {
    let id = "disk.usage"
    let title = "Disk & Storage"
    let symbol = "internaldrive"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var volumes: [DiskVolume] = []
    @Published var folders: [HomeFolder] = []
    @Published var status: String = ""

    var view: AnyView { AnyView(DiskUsageView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    func refresh() {
        status = "Measuring…"
        // NOTE: On APFS the root "/" is the sealed read-only system volume — its df "Used"
        // covers only the system, not user data. /System/Volumes/Data's "Available" is the
        // true container free space, so the Data volume is what we display as "Macintosh HD".
        ShellRunner.run("df -k -P | tail -n +2") { [weak self] out in
            guard let self else { return }
            var vols: [DiskVolume] = []
            for line in out.split(separator: "\n") {
                let fields = line.split(separator: " ", omittingEmptySubsequences: true)
                guard fields.count >= 6, fields[0].hasPrefix("/dev/") else { continue }
                let mount = fields[5...].joined(separator: " ")
                guard mount == "/System/Volumes/Data" || mount.hasPrefix("/Volumes/") else { continue }
                let totalKB = UInt64(fields[1]) ?? 0
                let freeKB = UInt64(fields[3]) ?? 0
                let name = mount == "/System/Volumes/Data" ? "Macintosh HD" : (mount as NSString).lastPathComponent
                vols.append(DiskVolume(
                    id: mount,
                    name: name,
                    free: freeKB * 1024,
                    total: totalKB * 1024
                ))
            }
            self.volumes = vols
        }
        ShellRunner.run(
            "for d in Desktop Documents Downloads Movies Music Pictures Library; do s=$(du -sk \"$HOME/$d\" 2>/dev/null | cut -f1); echo \"$d|${s:-0}\"; done"
        ) { [weak self] out in
            guard let self else { return }
            var list: [HomeFolder] = []
            for line in out.split(separator: "\n") {
                let parts = line.split(separator: "|", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let name = String(parts[0])
                let kb = UInt64(parts[1]) ?? 0
                let path = NSHomeDirectory() + "/" + name
                list.append(HomeFolder(id: path, name: name, path: path, bytes: kb * 1024))
            }
            self.folders = list.sorted { $0.bytes > $1.bytes }
            self.status = ""
        }
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }
}

struct DiskUsageView: View {
    @ObservedObject var module: DiskUsageModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(module.volumes) { vol in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(vol.name).font(.system(size: 12, weight: .medium))
                        Spacer()
                        Text("\(fmt(vol.free)) free of \(fmt(vol.total))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: vol.usedPercent)
                        .progressViewStyle(.linear)
                        .tint(vol.usedPercent > 0.9 ? .red : .accentColor)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
            }

            if !module.folders.isEmpty {
                Text("Biggest home folders")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                VStack(spacing: 6) {
                    ForEach(0..<folderRows.count, id: \.self) { rowIndex in
                        HStack(spacing: 8) {
                            ForEach(0..<folderRows[rowIndex].count, id: \.self) { columnIndex in
                                folderTile(folderRows[rowIndex][columnIndex])
                            }
                            if folderRows[rowIndex].count == 1 {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            }
                        }
                    }
                }
            }

            HStack {
                if !module.status.isEmpty {
                    Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh") { module.refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private var folderRows: [[HomeFolder]] {
        var rows: [[HomeFolder]] = []
        var index = 0
        while index < module.folders.count {
            rows.append(Array(module.folders[index..<min(index + 2, module.folders.count)]))
            index += 2
        }
        return rows
    }

    private func folderTile(_ folder: HomeFolder) -> some View {
        HStack(spacing: 8) {
            Text(folder.name)
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(fmt(folder.bytes))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize()
            Button {
                module.reveal(folder.path)
            } label: {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 9.5))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Reveal \(folder.name) in Finder")
            .accessibilityLabel("Reveal \(folder.name)")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
    }

    private func fmt(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

// MARK: - Battery & Power

@MainActor
final class BatteryModule: Module, ObservableObject {
    let id = "battery.power"
    let title = "Battery & Power"
    let symbol = "battery.75"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var charge: String = "…"
    @Published var source: String = ""
    @Published var timeRemaining: String = ""
    @Published var cycles: String = "—"
    @Published var health: String = "—"
    @Published var status: String = ""

    var view: AnyView { AnyView(BatteryView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    func refresh() {
        ShellRunner.run("pmset -g batt") { [weak self] out in
            guard let self else { return }
            for line in out.split(separator: "\n") {
                let text = String(line)
                if text.contains("drawing from") {
                    self.source = text.contains("AC Power") ? "Power adapter" : "Battery"
                }
                if text.contains("%") {
                    if let semicolon = text.split(separator: ";").first,
                       let pct = semicolon.split(separator: "\t").last {
                        self.charge = String(pct).trimmingCharacters(in: .whitespaces)
                    }
                    let parts = text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                    for part in parts where part.contains("remaining") {
                        self.timeRemaining = part.replacingOccurrences(of: " remaining", with: "")
                            .replacingOccurrences(of: "present: true", with: "")
                            .trimmingCharacters(in: .whitespaces)
                    }
                }
            }
        }
        ShellRunner.run("ioreg -rn AppleSmartBattery 2>/dev/null") { [weak self] out in
            guard let self else { return }
            // Only the ioreg probe can decide if a battery exists — checking `charge`
            // here races with the pmset callback and false-fails on real laptops.
            if !out.contains("AppleSmartBattery") {
                self.status = "No battery detected (desktop Mac?)"
                return
            }
            if let cycles = Self.intValue("CycleCount", in: out) {
                self.cycles = "\(cycles)"
            }
            let maxCap = Self.intValue("AppleRawMaxCapacity", in: out) ?? Self.intValue("MaxCapacity", in: out)
            let design = Self.intValue("DesignCapacity", in: out)
            if let maxCap, let design, design > 0 {
                let pct = Double(maxCap) / Double(design) * 100
                self.health = String(format: "%.0f%%", pct)
            }
            self.status = ""
        }
    }

    private static func intValue(_ key: String, in text: String) -> Int? {
        guard let range = text.range(of: "\"\(key)\" = ") else { return nil }
        let rest = text[range.upperBound...]
        let digits = rest.prefix { $0.isNumber }
        return Int(digits)
    }
}

struct BatteryView: View {
    @ObservedObject var module: BatteryModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 6) {
                ForEach(0..<rowsGrouped.count, id: \.self) { rowIndex in
                    HStack(spacing: 8) {
                        ForEach(0..<rowsGrouped[rowIndex].count, id: \.self) { columnIndex in
                            statBox(rowsGrouped[rowIndex][columnIndex].0, rowsGrouped[rowIndex][columnIndex].1)
                        }
                        if rowsGrouped[rowIndex].count == 1 {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                if !module.status.isEmpty {
                    Text(module.status)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Refresh") { module.refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private var statItems: [(String, String)] {
        var items = [("Charge", module.charge)]
        if !module.source.isEmpty { items.append(("Source", module.source)) }
        if !module.timeRemaining.isEmpty, module.timeRemaining != "(no estimate)" {
            items.append(("Time remaining", module.timeRemaining))
        }
        items.append(("Health", module.health))
        items.append(("Cycle count", module.cycles))
        return items
    }

    private var rowsGrouped: [[(String, String)]] {
        var rows: [[(String, String)]] = []
        var index = 0
        while index < statItems.count {
            rows.append(Array(statItems[index..<min(index + 2, statItems.count)]))
            index += 2
        }
        return rows
    }

    private func statBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

// MARK: - Trash

@MainActor
final class TrashModule: Module, ObservableObject {
    let id = "system.trash"
    let title = "Trash"
    let symbol = "trash"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var sizeText: String = "…"
    @Published var status: String = ""

    var view: AnyView { AnyView(TrashView(module: self)) }
    func commands() -> [Command] {
        [Command(title: "Empty Trash", keywords: ["trash", "empty", "clean"]) { [weak self] in self?.empty() }]
    }
    func start() { refresh() }
    func stop() {}

    func refresh() {
        ShellRunner.run("du -sk \"$HOME/.Trash\" 2>/dev/null | cut -f1") { [weak self] out in
            guard let self else { return }
            let kb = UInt64(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            self.sizeText = ByteCountFormatter.string(fromByteCount: Int64(kb * 1024), countStyle: .file)
        }
    }

    func empty() {
        let alert = NSAlert()
        alert.messageText = "Empty the Trash?"
        alert.informativeText = "This permanently deletes everything in the Trash."
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        status = "Emptying…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            let trash = NSHomeDirectory() + "/.Trash"
            var removed = 0
            var failed = 0
            let items = (try? fm.contentsOfDirectory(atPath: trash)) ?? []
            for item in items {
                do {
                    try fm.removeItem(atPath: trash + "/" + item)
                    removed += 1
                } catch {
                    failed += 1
                }
            }
            DispatchQueue.main.async {
                self?.status = failed == 0
                    ? "Removed \(removed) item(s)."
                    : "Removed \(removed), could not remove \(failed)."
                self?.refresh()
            }
        }
    }
}

struct TrashView: View {
    @ObservedObject var module: TrashModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                Text("Trash size: \(module.sizeText)")
                    .font(.system(size: 12))
                Spacer()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))

            HStack(spacing: 8) {
                Button("Empty Trash") { module.empty() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Recount") { module.refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                if !module.status.isEmpty {
                    Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Power actions

@MainActor
final class SystemPowerModule: Module, ObservableObject {
    let id = "system.power"
    let title = "Quick Actions"
    let symbol = "power"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var status: String = ""

    var view: AnyView { AnyView(SystemPowerView(module: self)) }
    func commands() -> [Command] {
        [
            Command(title: "Lock Screen", keywords: ["lock"]) { [weak self] in self?.lockScreen() },
            Command(title: "Sleep Display", keywords: ["sleep", "display"]) { [weak self] in self?.sleepDisplay() }
        ]
    }
    func start() {}
    func stop() {}

    func lockScreen() {
        ShellRunner.run("osascript -e 'tell application \"System Events\" to keystroke \"q\" using {command down, control down}'") { [weak self] _ in
            self?.status = "Locked. (Needs Accessibility permission for System Events.)"
        }
    }

    func sleepDisplay() {
        ShellRunner.run("pmset displaysleepnow") { [weak self] _ in
            self?.status = "Display asleep."
        }
    }

    func restart() {
        confirm(title: "Restart this Mac?", button: "Restart") {
            ShellRunner.run("osascript -e 'tell application \"System Events\" to restart'") { [weak self] _ in
                self?.status = "Restart requested."
            }
        }
    }

    func shutDown() {
        confirm(title: "Shut down this Mac?", button: "Shut Down") {
            ShellRunner.run("osascript -e 'tell application \"System Events\" to shut down'") { [weak self] _ in
                self?.status = "Shutdown requested."
            }
        }
    }

    private func confirm(title: String, button: String, action: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { action() }
    }
}

struct SystemPowerView: View {
    @ObservedObject var module: SystemPowerModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8) {
                Button("Lock Screen") { module.lockScreen() }
                Button("Sleep Display") { module.sleepDisplay() }
                Button("Restart…") { module.restart() }
                    .foregroundStyle(.red)
                Button("Shut Down…") { module.shutDown() }
                    .foregroundStyle(.red)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}
