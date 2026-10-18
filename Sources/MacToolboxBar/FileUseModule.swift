import Foundation

@MainActor final class FileUseModule: InspectionModule {
    init() {
        super.init(id: "dev.fileuse", title: "File Use Inspector", symbol: "doc.text.magnifyingglass",
                   info: "Find accessible processes holding a selected file or files beneath a folder, inspired by PowerToys File Locksmith. Open handles do not necessarily mean an exclusive lock.",
                   pathPrompt: "Choose a file or folder. Folder scans are recursive and limited to 12 seconds.", allowsFiles: true,
                   collect: FileUseCollector.collect)
    }
}
struct FileUseReading: Sendable {
    var pid = ""; var command = ""; var descriptor = ""; var access = ""; var name = ""
}
enum FileUseCollector {
    static func parse(_ text: String) -> [FileUseReading] {
        var rows: [FileUseReading] = []
        var process = FileUseReading(); var file: FileUseReading?
        for line in text.components(separatedBy: "\n") where !line.isEmpty {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": if let file { rows.append(file) }; file = nil; process = FileUseReading(pid: value)
            case "c": process.command = value
            case "f": if let file { rows.append(file) }; file = process; file?.descriptor = value
            case "a": file?.access = value
            case "n": file?.name = value
            default: break
            }
        }
        if let file { rows.append(file) }
        return rows.filter { !$0.pid.isEmpty && !$0.name.isEmpty }
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        var report = InspectionReport(summary: "Choose an existing file or folder.")
        guard !request.path.isEmpty else { return report }
        let path = FileToolSupport.path(request.path)
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory) else { return report }
        var args = ["-nP", "-Fpcfan"]
        args += directory.boolValue ? ["+D", path] : ["--", path]
        let result = DiagnosticCommand.run("/usr/sbin/lsof", args, timeout: 12)
        let rows = parse(result.output)
        report.summary = "\(rows.count) open-file record(s) · \(Set(rows.map(\.pid)).count) accessible process(es)."
        report.add("Open files", rows.isEmpty ? "No accessible open handles were reported. This does not prove the file is unused." : rows.map {
            "PID \($0.pid) · \($0.command)\nDescriptor: \($0.descriptor) · Access: \($0.access.isEmpty ? "not reported" : $0.access)\n\($0.name)"
        }.joined(separator: "\n\n"), expanded: true)
        if result.timedOut || result.output.contains("[Output limited") { report.warnings.append("The scan was bounded; results are incomplete.") }
        if result.exitCode != 0, !rows.isEmpty || result.exitCode != 1 || !result.output.isEmpty {
            report.add("Scan notices", result.output.isEmpty ? "lsof exited with \(result.exitCode)." : String(result.output.suffix(2000)))
        }
        report.add("Scope", "Source: /usr/sbin/lsof, without administrator elevation. Other users, protected processes, unmounted paths and short-lived handles can be missing. Read / write access flags are r / w / u (read-write). This tool does not terminate processes or unlock files.")
        return report
    }
}
