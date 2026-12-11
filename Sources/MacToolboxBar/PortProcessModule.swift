import AppKit
import Foundation
import SwiftUI

struct PortEntry: Identifiable, Hashable {
    let id: String
    let command: String
    let pid: Int32
    let port: String
    let address: String
    let memoryMB: Int
}

@MainActor
final class PortProcessModule: Module, ObservableObject {
    let id = "dev.ports"
    let title = "Ports & Processes"
    let symbol = "network"
    let defaultPresets: Set<Preset> = [.developer]
    var menuBarTitle: String { "" }

    @Published var entries: [PortEntry] = []
    @Published var lastError: String = ""

    var view: AnyView { AnyView(PortProcessView(module: self)) }

    var autoRefreshInterval: TimeInterval? { 6 }
    func autoRefreshTick() { refresh() }

    func commands() -> [Command] {
        entries.prefix(8).map { e in
            Command(title: "Kill \(e.command) on \(e.port)", keywords: ["port", "kill", "\(e.port)"]) { [weak self] in
                self?.terminate(pid: e.pid)
            }
        }
    }

    func start() { refresh() }
    func stop() {}

    /// Guards against overlapping scans: this refresh ticks every 6s when
    /// auto-refresh is on, and a slow `lsof` used to stack up duplicates
    /// whose completions all landed on the main thread at once.
    private var refreshInFlight = false

    func refresh() {
        guard !refreshInFlight else { return }
        refreshInFlight = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let output = Self.runLsof()
            let memory = Self.memoryMap()
            let parsed = Self.parse(output, memory: memory)
            DispatchQueue.main.async {
                self?.entries = parsed
                self?.refreshInFlight = false
            }
        }
    }

    func terminate(pid: Int32) {
        if Darwin.kill(pid, SIGTERM) != 0 {
            lastError = "Could not kill \(pid): \(String(cString: strerror(errno)))"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
    }

    private nonisolated static func runLsof() -> String {
        let p = Process()
        p.launchPath = "/usr/sbin/lsof"
        p.arguments = ["-nP", "-iTCP", "-sTCP:LISTEN"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return text
    }

    /// pid → resident memory in MB, from one `ps` snapshot per refresh.
    private nonisolated static func memoryMap() -> [Int32: Int] {
        let out = ShellRunner.output("ps -Aceo pid,rss")
        var map: [Int32: Int] = [:]
        for line in out.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard fields.count >= 2, let pid = Int32(fields[0]), let kb = Int(fields[1]) else { continue }
            map[pid] = kb / 1024
        }
        return map
    }

    private nonisolated static func parse(_ text: String, memory: [Int32: Int]) -> [PortEntry] {
        var result: [PortEntry] = []
        let lines = text.split(separator: "\n")
        guard lines.count > 1 else { return result }
        for line in lines.dropFirst() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 9 else { continue }
            let command = parts[0]
            guard let pid = Int32(parts[1]) else { continue }
            let name = parts.dropFirst(8).joined(separator: " ")
            // name: address:port (LISTEN) — split on the LAST colon so IPv6
            // addresses like "[::1]:5000" don't get mangled.
            let cleaned = name.replacingOccurrences(of: " (LISTEN)", with: "")
            let port: String
            let address: String
            if let colon = cleaned.lastIndex(of: ":") {
                port = String(cleaned[cleaned.index(after: colon)...])
                let addr = String(cleaned[cleaned.startIndex..<colon])
                address = addr.isEmpty ? "*" : addr
            } else {
                port = cleaned
                address = "*"
            }
            let entry = PortEntry(id: "\(pid)-\(port)", command: command, pid: pid, port: port, address: address, memoryMB: memory[pid] ?? 0)
            if !result.contains(entry) { result.append(entry) }
        }
        return result.sorted {
            (Int($0.port) ?? Int.max) == (Int($1.port) ?? Int.max)
                ? $0.port < $1.port
                : (Int($0.port) ?? Int.max) < (Int($1.port) ?? Int.max)
        }
    }
}

struct PortProcessView: View {
    @ObservedObject var module: PortProcessModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                Button("Refresh") { module.refresh() }.buttonStyle(.borderless)
            }
            if module.entries.isEmpty {
                Text("No listening TCP ports found").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(module.entries) { e in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(e.command) — port \(e.port)")
                                    .font(.system(size: 12))
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 6) {
                                    Text("PID \(e.pid) on \(e.address)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                    if e.memoryMB > 0 {
                                        Text(memoryText(e.memoryMB))
                                            .font(.system(size: 10, weight: .medium, design: .rounded))
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                            Spacer(minLength: 8)
                            Button("Kill") { module.terminate(pid: e.pid) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.045))
                        )
                    }
                }
            }
            if !module.lastError.isEmpty {
                Text(module.lastError).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func memoryText(_ mb: Int) -> String {
        mb >= 1024 ? String(format: "%.1f GB", Double(mb) / 1024) : "\(mb) MB"
    }
}
