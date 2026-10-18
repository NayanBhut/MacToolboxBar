import Foundation

struct ExecutableResolution: Sendable {
    let name: String
    let app: String?
    let shell: String?
    let candidates: [String]
    var differs: Bool { app != shell }
}
@MainActor
final class EnvironmentInspectorModule: InspectionModule {
    init() {
        super.init(id: "dev.environment", title: "Environment Conflict Inspector", symbol: "arrow.triangle.branch",
                   info: "Compare this app's PATH with a login shell, find duplicate runtimes, and inspect executable versions and architectures.",
                   optionPrompt: "Login shell executable (absolute path)", collect: EnvironmentInspectorCollector.collect)
        if option.isEmpty { option = "/bin/zsh" }
    }
}
enum EnvironmentInspectorCollector {
    static let commands = ["node", "npm", "python3", "pip3", "java", "ruby", "swift", "git", "brew", "docker"]
    static func pathEntries(_ value: String) -> [String] {
        // Empty PATH components mean the current directory. Keep that meaning explicit.
        value.components(separatedBy: ":").map { $0.isEmpty ? FileManager.default.currentDirectoryPath : $0 }
    }
    static func candidates(_ name: String, paths: [String], executable: (String) -> Bool) -> [String] {
        var seen = Set<String>()
        return paths.map { URL(fileURLWithPath: $0).appendingPathComponent(name).standardizedFileURL.path }
            .filter { executable($0) && seen.insert($0).inserted }
    }
    static func parseShell(_ text: String) -> (path: String?, resolved: [String: String]) {
        var path: String?; var resolved: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("__MTB_PATH__=") { path = String(line.dropFirst("__MTB_PATH__=".count)) }
            if line.hasPrefix("__MTB_CMD__=") {
                let fields = line.dropFirst("__MTB_CMD__=".count).split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                if fields.count == 2, !fields[1].isEmpty { resolved[String(fields[0])] = String(fields[1]) }
            }
        }
        return (path, resolved)
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        let shell = request.option.isEmpty ? "/bin/zsh" : request.option
        guard shell.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: shell), ["zsh", "bash", "sh"].contains(URL(fileURLWithPath: shell).lastPathComponent) else {
            return InspectionReport(summary: "Choose an executable zsh, bash or sh by absolute path. Other shell syntaxes are not supported.")
        }
        var report = InspectionReport(summary: "Comparing the app environment with \(shell) as a login shell.")
        // Only emit a small allowlist; never dump the user's environment or credentials.
        let script = """
        printf '__MTB_PATH__=%s\\n' "$PATH"
        for mtb_command in node npm python3 pip3 java ruby swift git brew docker; do
          mtb_resolved=$(command -v "$mtb_command" 2>/dev/null)
          printf '__MTB_CMD__=%s\\t%s\\n' "$mtb_command" "$mtb_resolved"
        done
        """
        let shellResult = DiagnosticCommand.run(shell, ["-lc", script], timeout: 10)
        let parsed = parseShell(shellResult.output)
        let environment = ProcessInfo.processInfo.environment
        let appPath = environment["PATH"] ?? ""
        let appPaths = pathEntries(appPath)
        let shellPaths = parsed.path.map(pathEntries) ?? []
        let fm = FileManager.default
        let rows = commands.map { name in
            let app = candidates(name, paths: appPaths, executable: fm.isExecutableFile(atPath:)).first
            let paths = candidates(name, paths: appPaths + shellPaths + ["/opt/homebrew/bin", "/usr/local/bin"], executable: fm.isExecutableFile(atPath:))
            return ExecutableResolution(name: name, app: app, shell: parsed.resolved[name], candidates: paths)
        }
        if !shellResult.succeeded || parsed.path == nil {
            report.warnings.append("Login shell inspection failed or timed out. Shell results are unavailable, not missing commands.")
            report.add("Shell diagnostic", shellResult.output.isEmpty ? "No shell output." : shellResult.output)
        }
        let mismatches = parsed.path == nil ? [] : rows.filter(\.differs)
        report.summary = "\(mismatches.count) app / login-shell resolution difference(s)\n\(rows.filter { $0.candidates.count > 1 }.count) commands have multiple executable paths."
        report.add("Executable resolution", rows.map { row in
            "\(row.name)\(parsed.path != nil && row.differs ? " — DIFFERENT" : "")\nApp: \(row.app ?? "Not found in app PATH")\nLogin shell: \(parsed.path == nil ? "Unavailable" : row.shell ?? "Not found")\nCandidates: \(row.candidates.isEmpty ? "None found" : row.candidates.joined(separator: "\n  "))"
        }.joined(separator: "\n\n"), expanded: true)
        report.add("App PATH (in search order)", appPaths.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        report.add("Login-shell PATH (in search order)", parsed.path == nil ? "Unavailable" : shellPaths.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        let duplicates = Dictionary(grouping: appPaths, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        let missing = Array(Set(appPaths + shellPaths)).filter { !fm.fileExists(atPath: $0) }.sorted()
        report.add("PATH hygiene", "Repeated app PATH entries:\n\(duplicates.isEmpty ? "None" : duplicates.joined(separator: "\n"))\n\nNonexistent directories:\n\(missing.isEmpty ? "None" : missing.joined(separator: "\n"))")
        var versions: [String] = []
        for name in ["node", "python3", "java", "ruby", "swift", "git", "brew"] {
            guard !Task.isCancelled, let row = rows.first(where: { $0.name == name }) else { continue }
            // Inspect at most the selected app and shell executable for each runtime.
            for path in Array(Set([row.app, row.shell].compactMap { $0 })).sorted() where path.hasPrefix("/") && fm.isExecutableFile(atPath: path) {
                let result = DiagnosticCommand.run(path, [name == "java" ? "-version" : "--version"], timeout: 4)
                let architecture = DiagnosticCommand.run("/usr/bin/file", ["-L", "-b", path], timeout: 2)
                versions.append("\(path)\n\(result.succeeded ? String(result.output.prefix(1200)) : "Version unavailable: \(String(result.output.prefix(250)))")\n\(architecture.output)")
            }
        }
        report.add("Versions and executable formats", versions.isEmpty ? "No supported executables resolved." : versions.joined(separator: "\n\n"))
        let translation = DiagnosticCommand.run("/usr/sbin/sysctl", ["-in", "sysctl.proc_translated"])
        let architecture = DiagnosticCommand.run("/usr/bin/uname", ["-m"])
        report.add("App process and developer tools", "Architecture: \(architecture.output)\nRunning under Rosetta: \(translation.succeeded ? (translation.output == "1" ? "Yes" : "No") : "Not reported by this system")\nDEVELOPER_DIR override: \(environment["DEVELOPER_DIR"] ?? "Not set")\n\n\(DiagnosticCommand.run("/usr/bin/xcode-select", ["-p"]).output)")
        report.add("How to use the findings", "The first executable found in PATH normally wins. Different paths / versions can explain a command working in one context but failing in another. Multiple installations are not inherently broken. A login shell sample may differ from an interactive Terminal session: aliases, functions, shell-specific version managers and session changes can affect resolution. Startup files run as they normally do for a login shell; this tool makes no edits. Other environment variables and credentials are not included.")
        return report
    }
}
