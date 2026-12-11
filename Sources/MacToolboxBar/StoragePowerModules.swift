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
    /// Shell jobs spawned by the current refresh (df + du). `du` over
    /// ~/Library can outlast the 14s auto-refresh interval; without this
    /// guard scans stack up and their completions burst onto the main
    /// thread together, stalling clicks.
    private var refreshJobsInFlight = 0

    var view: AnyView { AnyView(DiskUsageView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    var autoRefreshInterval: TimeInterval? { 14 }
    func autoRefreshTick() { refresh() }

    func refresh() {
        guard refreshJobsInFlight == 0 else { return }
        refreshJobsInFlight = 2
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
            self.refreshJobsInFlight -= 1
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
            self.refreshJobsInFlight -= 1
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

// MARK: - Top 10 largest folders

struct TopFolderEntry: Identifiable, Sendable {
    var id: String { path }
    let path: String
    var name: String { (path as NSString).lastPathComponent }
    let bytes: UInt64
}

/// Lists the 10 biggest *immediate* subfolders of a chosen root (Home by
/// default), biggest first. Sizes come from one `du -k -d 1` pass, so a
/// parent's size isn't double-counted by its children — use "Scan Inside"
/// on a row to drill down. Removal is always Move to Trash (recoverable),
/// never a permanent delete.
@MainActor
final class TopFoldersModule: Module, ObservableObject {
    let id = "disk.topfolders"
    let title = "Top 10 Largest Folders"
    let symbol = "folder.fill"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var inputPath: String = UserDefaults.standard.string(forKey: "disk.topfolders.path") ?? NSHomeDirectory() {
        didSet { UserDefaults.standard.set(inputPath, forKey: "disk.topfolders.path") }
    }
    @Published var folders: [TopFolderEntry] = []
    @Published var rootPath: String = ""
    @Published var scanning = false
    @Published var status = "Rescans automatically every hour (and on demand). Reveal checks a folder in Finder; Move to Trash frees space only after you empty Trash."
    @Published var scannedAt: Date?
    private var scanGeneration = 0
    private var hourlyTimer: Timer?

    var view: AnyView { AnyView(TopFoldersView(module: self)) }
    func commands() -> [Command] {
        [Command(title: "Scan top 10 largest folders", keywords: ["top folders", "largest folders", "biggest folders", "disk space", "clean"]) { [weak self] in self?.scan() }]
    }
    func start() {
        // Scan once now so ranked data is ready whenever the panel opens,
        // then re-scan the same folder every hour in the background.
        scan()
        hourlyTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scan() }
        }
        hourlyTimer = timer
    }
    func stop() {
        hourlyTimer?.invalidate()
        hourlyTimer = nil
        scanGeneration += 1
        scanning = false
        // Silent end so a disable mid-scan can't leave a stuck ⏳ menu-bar label.
        LongRunningTasks.shared.end(id: "disk.topfolders.scan")
    }

    func scan() {
        guard !scanning else { return }
        let expanded = (inputPath as NSString).expandingTildeInPath
        let root = URL(fileURLWithPath: expanded).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue else {
            status = "Choose an existing folder to scan (or type a path like ~/Library)."
            return
        }
        scanning = true
        folders = []
        scannedAt = nil
        status = "Measuring \(root)… large folders can take a minute."
        LongRunningTasks.shared.begin(id: "disk.topfolders.scan", label: "Scanning top 10 folders")
        CompletionNotifier.notify(id: "disk.topfolders.scan.start", title: "Top 10 scan started", body: "Measuring the biggest folders in \(root)…")
        scanGeneration += 1
        let token = scanGeneration
        // One `du -d 1` pass: output is just the root's immediate children + the root total.
        ShellRunner.run("du -k -d 1 \(ShellRunner.quote(root)) 2>/dev/null") { [weak self] out in
            guard let self, token == self.scanGeneration else { return }
            self.scanning = false
            var entries: [TopFolderEntry] = []
            for line in out.split(separator: "\n") {
                guard let tab = line.firstIndex(of: "\t") else { continue }
                guard let kb = UInt64(line[..<tab]) else { continue }
                let path = String(line[line.index(after: tab)...])
                guard path != root else { continue } // drop the root-total line
                entries.append(TopFolderEntry(path: path, bytes: kb * 1024))
            }
            entries.sort { $0.bytes == $1.bytes ? $0.name < $1.name : $0.bytes > $1.bytes }
            // Standard personal folders at the top of Home are skipped — they're
            // content, not cleanup candidates. Scan inside one to see its innards.
            let sawChildren = !entries.isEmpty
            entries = entries.filter { !Self.isStandardHomeFolder($0.path) }
            self.folders = Array(entries.prefix(10))
            self.rootPath = root
            self.scannedAt = Date()
            if out.isEmpty {
                self.status = "Could not measure \(root) — check the folder exists and is readable."
            } else if self.folders.isEmpty {
                self.status = sawChildren
                    ? "Only standard home folders (Desktop, Documents…) here — pick a different folder to scan."
                    : "No subfolders inside \(root)."
            } else {
                self.status = "Top \(self.folders.count) folder(s) in \(root) (standard home folders skipped)."
            }
            let completeBody: String
            if let top = self.folders.first {
                completeBody = "\(root) · #1 \(top.name) (\(ByteCountFormatter.string(fromByteCount: Int64(top.bytes), countStyle: .file)))"
            } else if out.isEmpty {
                completeBody = "Could not measure \(root)."
            } else {
                completeBody = sawChildren
                    ? "Only standard home folders in \(root)."
                    : "No subfolders found in \(root)."
            }
            LongRunningTasks.shared.end(id: "disk.topfolders.scan", notifyTitle: "Top 10 scan completed", notifyBody: completeBody)
        }
    }

    func scanPreset(_ path: String) {
        inputPath = path
        scan()
    }

    /// Standard personal folders directly under Home (Desktop, Documents,
    /// Downloads…) — excluded from the Home ranking only; scanning inside
    /// them still lists their subfolders normally.
    private static func isStandardHomeFolder(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        guard (path as NSString).deletingLastPathComponent == home else { return false }
        let standard: Set<String> = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public"]
        return standard.contains((path as NSString).lastPathComponent)
    }

    func scanInside(_ entry: TopFolderEntry) {
        inputPath = entry.path
        scan()
    }

    func reveal(_ entry: TopFolderEntry) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
    }

    /// Why trashing must be refused, or nil when it's safe to offer the button.
    /// Scanning *inside* a protected folder is still fine — only moving the
    /// protected folder itself is blocked.
    func protectionReason(_ entry: TopFolderEntry) -> String? {
        let home = NSHomeDirectory()
        let protectedRoots: Set<String> = ["/", "/System", "/Library", "/usr", "/bin", "/sbin", "/Applications", "/private", "/dev", "/Volumes", "/Users", "/cores", "/etc", "/var", home, home + "/Library"]
        if protectedRoots.contains(entry.path) || entry.path.hasPrefix("/System/") {
            return "Protected folder — use Scan Inside to remove individual subfolders instead."
        }
        return nil
    }

    func moveToTrash(_ entry: TopFolderEntry) {
        guard protectionReason(entry) == nil else { return }
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Move “\(entry.name)” to the Trash?"
        alert.informativeText = "\(sizeText) · \(entry.path)\n\nThis is not a permanent delete — restore it from Trash any time. Disk space is freed only when you empty the Trash."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let name = entry.name
        let path = entry.path
        LongRunningTasks.shared.begin(id: "disk.topfolders.trash", label: "Moving \(name) to Trash")
        status = "Moving \(name) to Trash…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var errorText: String?
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
            } catch {
                errorText = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self else { return }
                LongRunningTasks.shared.end(id: "disk.topfolders.trash",
                    notifyTitle: errorText == nil ? "Moved to Trash" : "Could not move to Trash",
                    notifyBody: errorText ?? "\(name) (\(sizeText)) is in the Trash. Empty Trash to reclaim the space.")
                if let errorText {
                    self.status = "Could not move \(name) to Trash: \(errorText)"
                } else {
                    self.folders.removeAll { $0.path == path }
                    self.status = "Moved \(name) (\(sizeText)) to Trash — restore it from Trash if needed, or empty Trash to reclaim the space now."
                }
            }
        }
    }
}

struct TopFoldersView: View {
    @ObservedObject var module: TopFoldersModule
    @AppStorage("disk.topfolders.onlyBig") private var onlyBig = false

    /// "Big" = at least 1 GB on disk; "HUGE" badge from 10 GB up.
    private let bigThreshold: UInt64 = 1_000_000_000
    private let hugeThreshold: UInt64 = 10_000_000_000

    private var bigFolders: [TopFolderEntry] {
        module.folders.filter { $0.bytes >= bigThreshold }
    }

    private var displayedRows: [(offset: Int, element: TopFolderEntry)] {
        Array(module.folders.enumerated()).filter { !onlyBig || $0.element.bytes >= bigThreshold }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Folder to scan (default: Home)", text: $module.inputPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .disabled(module.scanning)
                Button("Choose…") {
                    if let path = FileToolSupport.choose(files: false, directories: true).first {
                        module.inputPath = path
                        module.scan()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(module.scanning)
            }

            HStack(spacing: 8) {
                Button(module.scanning ? "Scanning…" : "Scan Top 10") { module.scan() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(module.scanning || module.inputPath.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Home") { module.scanPreset(NSHomeDirectory()) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(module.scanning)
                Button("~/Projects") { module.scanPreset((NSHomeDirectory() as NSString).appendingPathComponent("Projects")) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(module.scanning)
                Button("~/Library") { module.scanPreset((NSHomeDirectory() as NSString).appendingPathComponent("Library")) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(module.scanning)
                if module.scanning { ProgressView().controlSize(.small) }
            }

            Text(module.status)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !module.folders.isEmpty {
                HStack(spacing: 8) {
                    Text("\(bigFolders.count) big folder(s) ≥ 1 GB in Top 10 · \(fmt(bigFolders.reduce(0) { $0 + $1.bytes }))")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button(onlyBig ? "Show all" : "Only big ≥ 1 GB") { onlyBig.toggle() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .help("Filter the list to folders of 1 GB or more")
                        .accessibilityLabel(onlyBig ? "Show all folders" : "Show only big folders of at least 1 GB")
                }
            }

            if module.folders.isEmpty && !module.scanning {
                Text(module.scannedAt == nil
                     ? "No results yet. Press Scan Top 10 to rank the biggest folders at the top of the chosen folder."
                     : "Nothing to show for this scan.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(displayedRows, id: \.element.id) { index, entry in
                    folderRow(entry, rank: index + 1)
                }
                if onlyBig && displayedRows.isEmpty && !module.folders.isEmpty {
                    Text("No folders 1 GB or bigger in this scan — press “Show all” to see everything.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let scannedAt = module.scannedAt {
                Text("Scanned \(scannedAt.formatted(date: .abbreviated, time: .shortened)) · on-disk sizes (du) · Reveal opens Finder, Scan Inside drills deeper, Move to Trash is recoverable from Trash.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var topBytes: UInt64 { module.folders.first?.bytes ?? 1 }

    private func folderRow(_ entry: TopFolderEntry, rank: Int) -> some View {
        let reason = module.protectionReason(entry)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Text("#\(rank)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .leading)
                Image(systemName: "folder.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(entry.name)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        if entry.bytes >= bigThreshold {
                            let huge = entry.bytes >= hugeThreshold
                            Text(huge ? "HUGE" : "BIG")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill((huge ? Color.red : Color.orange).opacity(0.18)))
                                .foregroundStyle(huge ? Color.red : Color.orange)
                                .fixedSize()
                                .help(huge ? "10 GB or larger" : "1 GB or larger")
                        }
                    }
                    Text(entry.path)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(fmt(entry.bytes))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .fixedSize()
                    Text("\(Int(Double(entry.bytes) / Double(max(topBytes, 1)) * 100))% of #1")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            ProgressView(value: Double(entry.bytes), total: Double(max(topBytes, 1)))
                .progressViewStyle(.linear)
                .tint(.orange)
            HStack(spacing: 6) {
                Button("Reveal") { module.reveal(entry) }
                    .help("Show \(entry.name) in Finder")
                    .accessibilityLabel("Reveal \(entry.name) in Finder")
                Button("Scan Inside") { module.scanInside(entry) }
                    .help("List the biggest subfolders inside \(entry.name)")
                    .accessibilityLabel("Scan inside \(entry.name)")
                Spacer(minLength: 8)
                if let reason {
                    Label(reason, systemImage: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .help(reason)
                } else {
                    Button("Move to Trash") { module.moveToTrash(entry) }
                        .foregroundStyle(.red)
                        .help("Move \(entry.name) to Trash (recoverable until Trash is emptied)")
                        .accessibilityLabel("Move \(entry.name) to Trash")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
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
    /// Shell jobs from the current refresh (pmset + ioreg). Prevents
    /// overlapping probe passes if a tick lands while one is still running.
    private var refreshJobsInFlight = 0

    var view: AnyView { AnyView(BatteryView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    var autoRefreshInterval: TimeInterval? { 60 }
    func autoRefreshTick() { refresh() }

    func refresh() {
        guard refreshJobsInFlight == 0 else { return }
        refreshJobsInFlight = 2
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
            self.refreshJobsInFlight -= 1
        }
        ShellRunner.run("ioreg -rn AppleSmartBattery 2>/dev/null") { [weak self] out in
            guard let self else { return }
            self.refreshJobsInFlight -= 1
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

        LongRunningTasks.shared.begin(id: "trash.empty", label: "Emptying Trash")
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
                LongRunningTasks.shared.end(id: "trash.empty", notifyTitle: failed == 0 ? "Trash emptied" : "Trash partly emptied", notifyBody: failed == 0 ? "Removed \(removed) item(s) permanently." : "Removed \(removed) item(s); \(failed) could not be removed.")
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
