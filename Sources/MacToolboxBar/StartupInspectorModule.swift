import CryptoKit
import Foundation
import Security

@MainActor
final class StartupInspectorModule: InspectionModule {
    init() {
        super.init(id: "startup.largefiles", title: "Startup Inspector", symbol: "powerplug",
                   info: "Inspect launch agents and daemons, their executable paths and local signing metadata. Compare reports to spot additions. Nothing is disabled or uploaded.",
                   collect: StartupInspectorCollector.collect)
    }
}

enum StartupInspectorCollector {
    static func executable(_ plist: [String: Any]) -> String? {
        if let program = plist["Program"] as? String, !program.isEmpty { return program }
        return (plist["ProgramArguments"] as? [String])?.first
    }
    static func signing(_ path: String) -> String {
        var code: SecStaticCode?
        let create = SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code)
        guard create == errSecSuccess, let code else { return "Signing metadata unavailable (\(create))." }
        var raw: CFDictionary?
        let result = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &raw)
        guard result == errSecSuccess, let info = raw as? [String: Any] else { return result == errSecCSUnsigned ? "Unsigned." : "Signing metadata unavailable (\(result))." }
        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let adHoc = flags & 0x0002 != 0
        return "Signature: \(adHoc ? "Ad hoc (no signer identity)" : "Present")\nIdentifier: \(info[kSecCodeInfoIdentifier as String] as? String ?? "Not reported")\nTeam: \(info[kSecCodeInfoTeamIdentifier as String] as? String ?? "Not reported")"
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        var report = InspectionReport(summary: "Startup inventory")
        let roots = [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]
        let deadline = Date().addingTimeInterval(20)
        var count = 0
        for root in roots {
            guard !Task.isCancelled else { return report }
            guard FileManager.default.fileExists(atPath: root) else { report.add(root, "Folder not present."); continue }
            do {
                let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.fileSizeKey]).filter { $0.pathExtension == "plist" }.sorted { $0.path < $1.path }
                if urls.count > 100 { report.warnings.append("\(root): showing the first 100 of \(urls.count) job files.") }
                for url in urls.prefix(100) {
                    guard !Task.isCancelled, Date() < deadline else { report.warnings.append("Inspection stopped at its time limit; inventory is incomplete."); return report }
                    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_048_576,
                          let data = try? Data(contentsOf: url),
                          let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
                        report.warnings.append("Could not read a bounded property list: " + url.path); continue
                    }
                    count += 1
                    let path = executable(plist)
                    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    var lines = ["Job file: " + url.path, "SHA-256: " + hash,
                                 "Label: " + (plist["Label"] as? String ?? "Not specified"),
                                 "Run at load: \(plist["RunAtLoad"] as? Bool ?? false)",
                                 "Keep alive configured: \(plist["KeepAlive"] != nil)",
                                 "Executable: " + (path ?? "Not specified")]
                    if let path, path.hasPrefix("/") {
                        if FileManager.default.fileExists(atPath: path) { lines.append(signing(path)) }
                        else { lines.append("Executable path does not exist.") }
                    } else if path != nil { lines.append("Relative executable: launchd resolution is not inferred.") }
                    report.add(url.path, lines.joined(separator: "\n"))
                }
            } catch { report.warnings.append(root + ": " + error.localizedDescription) }
        }
        report.summary = "\(count) launch-agent / daemon files inspected."
        report.add("Scope and interpretation", "Sources: user LaunchAgents and /Library LaunchAgents / LaunchDaemons. Job files do not prove jobs are loaded. Signing metadata is not signature validation, notarization, or a malware verdict. Apple system jobs, background-task database entries, cron, browser extensions and shell startup scripts are outside this scan. Arguments and environment values are omitted. Nothing is uploaded.", expanded: true)
        return report
    }
}
