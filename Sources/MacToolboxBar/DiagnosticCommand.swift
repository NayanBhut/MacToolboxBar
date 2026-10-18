import Darwin
import Foundation

struct DiagnosticResult: Sendable {
    let output: String
    let exitCode: Int32
    let timedOut: Bool
    var succeeded: Bool { exitCode == 0 && !timedOut }
}

/// Bounded, read-only probes. File-backed output avoids pipe deadlocks on large reports.
enum DiagnosticCommand {
    static func run(_ executable: String, _ arguments: [String] = [], timeout: TimeInterval = 8, tailOutput: Bool = false) -> DiagnosticResult {
        guard !Task.isCancelled else { return DiagnosticResult(output: "Inspection cancelled.", exitCode: -1, timedOut: false) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else {
            return DiagnosticResult(output: "Could not create diagnostic output.", exitCode: -1, timedOut: false)
        }
        defer { try? handle.close(); try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = handle
        do { try process.run() } catch {
            return DiagnosticResult(output: error.localizedDescription, exitCode: -1, timedOut: false)
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while process.isRunning && !Task.isCancelled && ProcessInfo.processInfo.systemUptime < deadline { usleep(20_000) }
        let timedOut = process.isRunning && !Task.isCancelled
        if process.isRunning {
            process.terminate()
            usleep(100_000)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        let reader = try? FileHandle(forReadingFrom: url)
        defer { try? reader?.close() }
        let length = (try? reader?.seekToEnd()) ?? 0
        try? reader?.seek(toOffset: tailOutput && length > 256 * 1024 ? length - 256 * 1024 : 0)
        let data = (try? reader?.read(upToCount: 256 * 1024)) ?? Data()
        var output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if length > 256 * 1024 { output += tailOutput ? "\n[Most recent 256 KiB retained; older output omitted]" : "\n[Output limited to first 256 KiB]" }
        if timedOut { output += "\n[Probe timed out]" }
        return DiagnosticResult(output: output, exitCode: process.terminationStatus, timedOut: timedOut)
    }
}
