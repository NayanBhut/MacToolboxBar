import Foundation

struct ProjectProcess: Sendable {
    let pid: Int32
    let parent: Int32
    let bytes: UInt64
    let cpu: Double
    let name: String
}

@MainActor
final class ProjectResourceModule: InspectionModule {
    init() {
        super.init(id: "dev.projectresources", title: "Project Resource Map", symbol: "point.3.connected.trianglepath.dotted",
                   info: "Connect a project folder to running processes, listening ports, RAM and build caches. Scans only when requested.",
                   pathPrompt: "Select a project folder. Process ownership is inferred from working directories and parent processes.", collect: ProjectResourceCollector.collect)
    }
}
enum ProjectResourceCollector {
    static func processes(_ text: String) -> [ProjectProcess] {
        text.split(separator: "\n").compactMap { line in
            let p = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
            guard p.count == 5, let pid = Int32(p[0]), let parent = Int32(p[1]), let kb = UInt64(p[2]), let cpu = Double(p[3]) else { return nil }
            return ProjectProcess(pid: pid, parent: parent, bytes: kb * 1024, cpu: cpu, name: String(p[4]))
        }
    }
    static func workingDirectories(_ text: String) -> [Int32: String] {
        var pid: Int32?
        var result: [Int32: String] = [:]
        for line in text.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) }
            if line.first == "n", let pid { result[pid] = String(line.dropFirst()) }
        }
        return result
    }
    static func owners(_ processes: [ProjectProcess], directories: [Int32: String], root: String, exclude: Int32) -> [Int32: String] {
        var excluded: Set<Int32> = [exclude]
        var found: [Int32: String] = [:]
        for _ in 0..<processes.count {
            let before = excluded.count
            for p in processes where excluded.contains(p.parent) { excluded.insert(p.pid) }
            if excluded.count == before { break }
        }
        for p in processes where !excluded.contains(p.pid) {
            if let path = directories[p.pid], InspectionSupport.contains(path, root: root) { found[p.pid] = "Working directory: \(path)" }
        }
        for _ in 0..<processes.count {
            let before = found.count
            for p in processes where found[p.pid] == nil && !excluded.contains(p.pid) {
                if found[p.parent] != nil { found[p.pid] = "Child of PID \(p.parent) (inferred)" }
            }
            if found.count == before { break }
        }
        return found
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        guard let root = InspectionSupport.directory(request.path) else { return InspectionReport(summary: "Choose an existing project folder to inspect.") }
        var report = InspectionReport(summary: "Project: \(root)")
        let ps = report.probe("Process source", "/bin/ps", ["-axo", "pid=,ppid=,rss=,pcpu=,comm="])
        let cwd = report.probe("Working-directory source", "/usr/sbin/lsof", ["-a", "-d", "cwd", "-Fpn"], timeout: 10)
        let all = processes(ps.output)
        let ownership = owners(all, directories: workingDirectories(cwd.output), root: root, exclude: ProcessInfo.processInfo.processIdentifier)
        let matched = all.filter { ownership[$0.pid] != nil }.sorted { $0.bytes > $1.bytes }
        if ps.succeeded && cwd.succeeded {
            report.summary = "\(matched.count) project-linked processes · \(InspectionSupport.bytes(matched.reduce(0) { $0 + $1.bytes })) RSS\n\(root)"
        } else { report.warnings.append("Process attribution is incomplete because a source was unavailable.") }
        report.add("Project processes", matched.isEmpty ? "No accessible processes matched this folder at the sample time." : matched.map {
            "PID \($0.pid) · \(InspectionSupport.bytes($0.bytes)) RSS · \(String(format: "%.1f", $0.cpu))% CPU\n\($0.name)\n\(ownership[$0.pid] ?? "")"
        }.joined(separator: "\n\n"), expanded: true)
        let sockets = DiagnosticCommand.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"], timeout: 8)
        var pid: Int32?; var ports: [String] = []
        for line in sockets.output.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) }
            if line.first == "n", let pid, ownership[pid] != nil { ports.append("PID \(pid) · \(line.dropFirst())") }
        }
        report.add("Listening TCP endpoints", ports.isEmpty ? (sockets.succeeded || sockets.exitCode == 1 ? "No matching TCP listeners." : "Socket inspection unavailable: \(sockets.output)") : Array(Set(ports)).sorted().joined(separator: "\n"), expanded: true)
        let branch = DiagnosticCommand.run("/usr/bin/git", ["-C", root, "status", "--short", "--branch"])
        report.add("Git state", branch.succeeded ? branch.output : "This folder is not an accessible Git working tree.")
        var storage: [String] = []
        for folder in [".build", "node_modules", ".next", "build", "dist", "DerivedData", "Pods"] {
            if Task.isCancelled { break }
            let path = root + "/" + folder
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let (size, error) = InspectionSupport.allocatedSize(path)
            storage.append("\(folder): \(size.map(InspectionSupport.bytes) ?? "Unavailable: \(error ?? "unknown error")")")
        }
        report.add("Project build and dependency folders", storage.isEmpty ? "No known build / dependency folders found directly in this project." : storage.joined(separator: "\n"), expanded: true)
        report.add("Scope and interpretation", "Only accessible processes are inspected. GUI apps whose working directory is elsewhere may not be attributed. Parent ownership is an inference, not proof of exclusive use. RSS includes shared pages, so totals can overcount physical RAM. CPU is the ps lifetime average, with 100% representing one logical CPU. Folder sizes are allocated blocks from du, not guaranteed reclaimable space. No processes are stopped and no caches are deleted.")
        return report
    }
}
