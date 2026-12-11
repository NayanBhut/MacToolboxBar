import Foundation

/// Small helper for running shell commands off the main thread.
enum ShellRunner {
    @discardableResult
    static func output(_ command: String) -> String {
        let p = Process()
        p.launchPath = "/bin/zsh"
        p.arguments = ["-lc", command]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return "" }
        // Drain BEFORE waiting: if output exceeds the pipe buffer the child blocks on
        // write() and would deadlock against waitUntilExit().
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Runs `command` on a background queue and delivers the output on the main queue.
    static func run(_ command: String, then: @escaping (String) -> Void) {
        // Callers pass main-actor-isolated closures; the hop through the global
        // queue is safe because delivery happens on the main queue. Marking the
        // capture explicitly opted-out keeps newer Swift (6.3+) from treating
        // the cross-queue capture as a data-race error.
        nonisolated(unsafe) let completion = then
        DispatchQueue.global(qos: .userInitiated).async {
            let text = output(command)
            DispatchQueue.main.async { completion(text) }
        }
    }

    /// Single-quotes a value so it is safe to embed in a shell command.
    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
