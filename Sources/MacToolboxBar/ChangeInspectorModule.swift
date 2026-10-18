import CryptoKit
import Foundation

struct SystemInspectionSnapshot: Codable, Sendable {
    let version: Int
    let date: Date
    let scope: String
    let categories: [String: [String: String]]
}
struct SnapshotDifference: Sendable {
    var lines: [String] = []
    var count = 0
    var unavailable: [String] = []
}
@MainActor
final class ChangeInspectorModule: InspectionModule {
    init() {
        super.init(id: "system.changes", title: "What Changed?", symbol: "arrow.left.arrow.right.square",
                   info: "Save a local baseline, then compare background jobs, ports, DNS, proxy settings, tool versions and selected build folders. Tracks only changes after your baseline.",
                   pathPrompt: "Optional project folder for build-folder growth. Keep the same folder when comparing.", collect: ChangeInspectorCollector.collect)
        actions = [("baseline", "Save baseline"), ("compare", "Compare with baseline")]
    }
}
enum ChangeInspectorCollector {
    static func compare(_ before: SystemInspectionSnapshot, _ after: SystemInspectionSnapshot) -> SnapshotDifference {
        var result = SnapshotDifference()
        for category in Set(before.categories.keys).union(after.categories.keys).sorted() {
            guard let old = before.categories[category], let new = after.categories[category] else {
                result.unavailable.append("\(category): unavailable in one sample; no additions / removals inferred.")
                continue
            }
            for key in Set(old.keys).union(new.keys).sorted() where old[key] != new[key] {
                result.count += 1
                if let prior = old[key], let current = new[key] {
                    if category == "Build-folder bytes", let a = UInt64(prior), let b = UInt64(current) {
                        result.lines.append("\(category) · \(key)\n\(InspectionSupport.bytes(a)) → \(InspectionSupport.bytes(b)) (\(b >= a ? "+" : "−")\(InspectionSupport.bytes(b >= a ? b - a : a - b)))")
                    } else { result.lines.append("Changed · \(category) · \(key)\n\(prior) → \(current)") }
                } else if let current = new[key] { result.lines.append("Added · \(category) · \(key)\n\(current)") }
                else { result.lines.append("Removed · \(category) · \(key)\n\(old[key] ?? "")") }
            }
        }
        return result
    }
    static func sample(scope: String) -> (SystemInspectionSnapshot, [String]) {
        var categories: [String: [String: String]] = [:]
        var warnings: [String] = []
        let fm = FileManager.default
        var files: [String: String] = [:]
        var agentsReadable = true
        for root in [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] where fm.fileExists(atPath: root) {
            do {
                for name in try fm.contentsOfDirectory(atPath: root) where name.hasSuffix(".plist") || name.hasSuffix(".plist.disabled") {
                    if Task.isCancelled { break }
                    let path = root + "/" + name
                    let attrs = try fm.attributesOfItem(atPath: path)
                    guard (attrs[.size] as? NSNumber)?.intValue ?? 0 <= 1_048_576 else { throw CocoaError(.fileReadTooLarge) }
                    let digest = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path))).map { String(format: "%02x", $0) }.joined()
                    files[path] = digest
                }
            } catch { agentsReadable = false; warnings.append("Background-job files: \(error.localizedDescription)") }
        }
        if agentsReadable { categories["Background-job file hashes"] = files }
        let jobs = DiagnosticCommand.run("/bin/launchctl", ["list"])
        if jobs.succeeded {
            categories["Loaded user jobs"] = Dictionary(jobs.output.split(separator: "\n").dropFirst().compactMap { line -> (String, String)? in
                let parts = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
                guard parts.count == 3 else { return nil }
                return (String(parts[2]), "Loaded")
            }, uniquingKeysWith: { a, _ in a })
        } else { warnings.append("Loaded user jobs unavailable.") }
        let dns = DiagnosticCommand.run("/usr/sbin/scutil", ["--dns"])
        if dns.succeeded {
            let servers = dns.output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("nameserver[") }.compactMap { $0.components(separatedBy: " : ").last }
            categories["DNS servers"] = Dictionary(Set(servers).map { ($0, "Configured") }, uniquingKeysWith: { a, _ in a })
        } else { warnings.append("DNS configuration unavailable.") }
        let proxy = DiagnosticCommand.run("/usr/sbin/scutil", ["--proxy"])
        if proxy.succeeded {
            var entries: [String: String] = [:]
            for line in proxy.output.components(separatedBy: .newlines) {
                let parts = line.trimmingCharacters(in: .whitespaces).components(separatedBy: " : ")
                if parts.count == 2, !parts[0].allSatisfy(\.isNumber), !parts[1].contains("<array>") { entries[parts[0]] = parts[1] }
            }
            categories["Proxy settings"] = entries
        } else { warnings.append("Proxy settings unavailable.") }
        let ports = DiagnosticCommand.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"])
        if ports.succeeded || (ports.exitCode == 1 && ports.output.isEmpty) {
            var entries: [String: String] = [:]; var name = "Unknown"
            for line in ports.output.split(separator: "\n") {
                if line.first == "c" { name = String(line.dropFirst()) }
                if line.first == "n" { entries[name + " · " + line.dropFirst()] = "Listening" }
            }
            categories["Listening TCP endpoints"] = entries
        } else { warnings.append("Listening endpoints unavailable; that category is excluded.") }
        var versions: [String: String] = [:]
        for name in ["node", "python3", "ruby"] {
            let path = ["/opt/homebrew/bin/", "/usr/local/bin/", "/usr/bin/"].map { $0 + name }.first { fm.isExecutableFile(atPath: $0) }
            guard let path else { continue }
            let result = DiagnosticCommand.run(path, ["--version"], timeout: 3)
            if result.succeeded { versions[name] = path + " · " + result.output }
            else { warnings.append("\(name) version unavailable.") }
        }
        // Preserve unknown values rather than reporting failed probes as removed installations.
        if !warnings.contains(where: { $0.contains("version unavailable") }) { categories["Runtime versions"] = versions }
        let developer = DiagnosticCommand.run("/usr/bin/xcode-select", ["-p"])
        if developer.succeeded { categories["Developer directory"] = ["Path": developer.output] }
        if scope != "system" {
            var sizes: [String: String] = [:]; var complete = true
            for folder in [".build", "node_modules", ".next", "build", "dist", "Pods"] {
                let path = scope + "/" + folder
                guard fm.fileExists(atPath: path) else { continue }
                let (size, error) = InspectionSupport.allocatedSize(path, timeout: 3)
                if let size { sizes[path] = String(size) }
                else { complete = false; warnings.append("\(folder): \(error ?? "size unavailable")") }
            }
            if complete { categories["Build-folder bytes"] = sizes }
        }
        return (SystemInspectionSnapshot(version: 1, date: Date(), scope: scope, categories: categories), warnings)
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        let scope: String
        if request.path.isEmpty { scope = "system" }
        else if let folder = InspectionSupport.directory(request.path) { scope = folder }
        else { return InspectionReport(summary: "Choose an existing project folder or clear the optional path.") }
        var report = InspectionReport(summary: "Collecting a local system snapshot.")
        do {
            let folder = try InspectionSupport.storageDirectory()
            let file = folder.appendingPathComponent("change-baseline.json")
            if request.action != "baseline", !FileManager.default.fileExists(atPath: file.path) {
                report.summary = "No baseline exists yet. Save a baseline, then compare after something changes."
                return report
            }
            var before: SystemInspectionSnapshot?
            if request.action != "baseline" {
                before = try JSONDecoder().decode(SystemInspectionSnapshot.self, from: Data(contentsOf: file))
                guard before?.version == 1, before?.scope == scope else {
                    report.summary = "Baseline scope differs. Select the same optional project folder, or save a new baseline."
                    return report
                }
            }
            let (current, warnings) = sample(scope: scope)
            if Task.isCancelled { return InspectionReport(summary: "Cancelled.") }
            report.warnings = warnings
            if request.action == "baseline" {
                guard !current.categories.isEmpty else { report.summary = "No categories were measured; the existing baseline was preserved."; return report }
                if FileManager.default.fileExists(atPath: file.path) {
                    try Data(contentsOf: file).write(to: folder.appendingPathComponent("change-baseline.previous.json"), options: .atomic)
                }
                try JSONEncoder().encode(current).write(to: file, options: .atomic)
                report.summary = "Baseline saved: \(current.date.formatted()). \(current.categories.count) measured categories."
            } else if let before {
                let difference = compare(before, current)
                report.summary = "\(difference.count) recorded change(s) since \(before.date.formatted())."
                report.warnings += difference.unavailable
                report.add("Changes", difference.lines.isEmpty ? "No changes in categories available in both snapshots." : difference.lines.joined(separator: "\n\n"), expanded: true)
            }
            report.add("Current snapshot inventory", current.categories.keys.sorted().map { "\($0): \(current.categories[$0]?.count ?? 0) records" }.joined(separator: "\n"), expanded: true)
            report.add("Baseline and scope", "File: \(file.path)\nScope: \(scope)\n\nOnly these categories are tracked. File hashes reveal configuration changes without storing launch-job file contents. PIDs and CPU / RAM fluctuations are deliberately excluded. DNS and proxy settings, executable paths and TCP endpoints are stored locally. Changes before the baseline cannot be reconstructed. A previous baseline is retained when you replace it.")
        } catch { report.summary = "Snapshot operation failed."; report.warnings.append(error.localizedDescription) }
        return report
    }
}
