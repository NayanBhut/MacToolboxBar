import AppKit
import Foundation
import SwiftUI

// MARK: - AI Sessions

struct AISessionEntry: Identifiable, Sendable {
    let harness: String
    let sessionID: String
    let title: String
    let directory: String
    let updated: Date?
    let sizeBytes: UInt64?
    let messageCount: Int?
    /// File backing this session, or the shared store (OpenCode DB / Continue JSON).
    let storagePath: String
    let resumeCommand: String?
    /// Snippet of the first user prompt — what the session was about.
    let topic: String?

    var id: String { harness + "|" + sessionID }

    var subtitle: String {
        var parts: [String] = []
        if !directory.isEmpty { parts.append(directory) }
        if let updated { parts.append(updated.formatted(date: .abbreviated, time: .shortened)) }
        if let messageCount { parts.append("\(messageCount) messages") }
        if let sizeBytes {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file))
        } else {
            parts.append("in shared store")
        }
        return parts.joined(separator: " · ")
    }
}

/// One place that lists AI coding sessions from every harness that keeps them
/// locally on this Mac — OpenCode (SQLite DB), Codex and Claude Code
/// (per-session .jsonl files), Continue (shared JSON). Deleting a file-backed
/// session sends its file to Trash (recoverable); OpenCode sessions are
/// removed through `opencode session delete` (permanent, incl. child sessions).
@MainActor
final class AISessionsModule: Module, ObservableObject {
    let id = "ai.sessions"
    let title = "AI Sessions"
    let symbol = "sparkles"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var sessions: [AISessionEntry] = []
    @Published var query = ""
    @Published var scanning = false
    @Published var status = "Scans OpenCode, Codex, Claude Code and Continue session stores on this Mac."
    @Published var scannedAt: Date?
    private var scanGeneration = 0

    var view: AnyView { AnyView(AISessionsView(module: self)) }
    func commands() -> [Command] {
        [Command(title: "Refresh AI sessions", keywords: ["ai sessions", "opencode sessions", "codex sessions", "claude sessions", "delete sessions"]) { [weak self] in self?.scan() }]
    }
    func start() { scan() }
    func stop() { scanGeneration += 1; scanning = false }

    var filteredSessions: [AISessionEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return sessions }
        return sessions.filter {
            $0.title.lowercased().contains(q) || $0.directory.lowercased().contains(q) || $0.harness.lowercased().contains(q)
        }
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        status = "Scanning AI session stores…"
        scanGeneration += 1
        let token = scanGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Self.collect()
            DispatchQueue.main.async {
                guard let self, token == self.scanGeneration else { return }
                self.scanning = false
                self.sessions = found
                self.scannedAt = Date()
                let byHarness = Dictionary(grouping: found, by: { $0.harness }).mapValues(\.count)
                let summary = byHarness.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: " · ")
                self.status = found.isEmpty
                    ? "No AI sessions found in OpenCode, Codex, Claude Code or Continue stores."
                    : "\(found.count) session(s) — \(summary)."
            }
        }
    }

    func reveal(_ entry: AISessionEntry) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.storagePath)])
    }

    func copyResumeCommand(_ entry: AISessionEntry) {
        guard let command = entry.resumeCommand else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(command, forType: .string)
        status = "Copied resume command for Terminal: \(command)"
    }

    func delete(_ entry: AISessionEntry) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete this \(entry.harness) session?"
        if entry.harness == "OpenCode" {
            alert.informativeText = "“\(entry.title)”\n\(entry.directory)\n\nRemoved permanently via `opencode session delete`, including its child sessions. This cannot be undone via Trash."
        } else {
            alert.informativeText = "“\(entry.title)”\n\(entry.subtitle)\n\nIts file moves to the Trash (recoverable until Trash is emptied)."
        }
        alert.addButton(withTitle: "Delete Session")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        LongRunningTasks.shared.begin(id: "ai.sessions.delete", label: "Deleting \(entry.harness) session")
        status = "Deleting…"
        let harness = entry.harness
        let sessionID = entry.sessionID
        let storagePath = entry.storagePath
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (ok, detail) = Self.performDelete(harness: harness, sessionID: sessionID, storagePath: storagePath)
            DispatchQueue.main.async {
                guard let self else { return }
                LongRunningTasks.shared.end(id: "ai.sessions.delete",
                    notifyTitle: ok ? "AI session deleted" : "Delete failed",
                    notifyBody: ok ? "\(harness) session removed." : detail)
                if ok {
                    self.sessions.removeAll { $0.harness == harness && $0.sessionID == sessionID }
                    self.status = harness == "OpenCode"
                        ? "Deleted OpenCode session (permanent)."
                        : "Moved \(harness) session file to Trash — restore from Trash if needed."
                } else {
                    self.status = "Could not delete \(harness) session: \(detail)"
                }
            }
        }
    }

    // MARK: Collection (background)

    private nonisolated static func performDelete(harness: String, sessionID: String, storagePath: String) -> (Bool, String) {
        if harness == "OpenCode" {
            let (status, out) = runProcess("/bin/zsh", ["-lc", "opencode session delete \(ShellRunner.quote(sessionID))"])
            if status == 0 { return (true, "") }
            let tail = out.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.last ?? "opencode exited \(status)"
            return (false, tail)
        }
        if harness == "Continue" {
            return deleteContinueEntry(sessionID: sessionID, path: storagePath)
        }
        // File-backed harnesses (Codex, Claude Code): trash the session file.
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: storagePath), resultingItemURL: nil)
            return (true, "")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private nonisolated static func deleteContinueEntry(sessionID: String, path: String) -> (Bool, String) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              var array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return (false, "Could not read \(path).")
        }
        let before = array.count
        array.removeAll { continueID($0) == sessionID }
        guard array.count < before,
              let rewritten = try? JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .sortedKeys]) else {
            return (false, "Session not found in \(path).")
        }
        do {
            try rewritten.write(to: URL(fileURLWithPath: path), options: [.atomic])
            return (true, "")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private nonisolated static func collect() -> [AISessionEntry] {
        var out: [AISessionEntry] = []
        out += openCodeSessions()
        out += codexSessions()
        out += claudeCodeSessions()
        out += continueSessions()
        return out
    }

    private nonisolated static func openCodeSessions() -> [AISessionEntry] {
        let db = NSHomeDirectory() + "/.local/share/opencode/opencode.db"
        guard FileManager.default.fileExists(atPath: db) else { return [] }
        // v2 schema is current; legacy `session`/`message` kept for older rows.
        // first_text = first user message, so even untitled sessions show their topic.
        let queries = [
            (table: "session_v2", messages: "session_message",
             first: "(SELECT m.data FROM session_message m WHERE m.session_id = s.id AND m.type = 'user' ORDER BY m.seq ASC LIMIT 1)"),
            (table: "session", messages: "message",
             first: "(SELECT p.data FROM part p JOIN message m ON m.id = p.message_id WHERE p.session_id = s.id AND json_extract(p.data,'$.type') = 'text' AND json_extract(m.data,'$.role') = 'user' ORDER BY m.time_created ASC LIMIT 1)"),
        ]
        var seen: Set<String> = []
        var results: [AISessionEntry] = []
        for (table, messages, first) in queries {
            let sql = """
            SELECT s.id, ifnull(s.title,'') AS title, s.directory, s.time_updated, \
            (SELECT COUNT(*) FROM \(messages) m WHERE m.session_id = s.id) AS msgs, \
            \(first) AS first_text \
            FROM \(table) s WHERE s.parent_id IS NULL ORDER BY s.time_updated DESC
            """
            let (status, out) = runProcess("/usr/bin/sqlite3", ["-readonly", "-json", db, sql])
            guard status == 0, let data = out.data(using: .utf8),
                  let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { continue }
            for row in rows {
                guard let id = row["id"] as? String, seen.insert(id).inserted else { continue }
                let topic = (row["first_text"] as? String).flatMap { textField($0) }.flatMap { topicText($0) }
                var title = row["title"] as? String ?? ""
                if title.isEmpty || title.hasPrefix("New session -") {
                    title = topic.map { truncated($0, 80) } ?? "OpenCode session \(id.suffix(6))"
                }
                let updatedMs = (row["time_updated"] as? NSNumber)?.doubleValue ?? 0
                results.append(AISessionEntry(
                    harness: "OpenCode",
                    sessionID: id,
                    title: title,
                    directory: row["directory"] as? String ?? "",
                    updated: updatedMs > 0 ? Date(timeIntervalSince1970: updatedMs / 1000) : nil,
                    sizeBytes: nil,
                    messageCount: row["msgs"] as? Int,
                    storagePath: db,
                    resumeCommand: "opencode --session \(id)",
                    topic: topic))
            }
        }
        return results
    }

    private nonisolated static func codexSessions() -> [AISessionEntry] {
        let root = NSHomeDirectory() + "/.codex/sessions"
        return jsonlSessions(root: root, harness: "Codex") { lines, path in
            var id: String?
            var cwd = ""
            var updated: Date?
            var topic: String?
            var sawApprovalPrompt = false
            for line in lines {
                guard let obj = jsonObject(line) else { continue }
                let payload = obj["payload"] as? [String: Any] ?? [:]
                if obj["type"] as? String == "session_meta" {
                    id = (payload["id"] as? String) ?? (payload["session_id"] as? String)
                    cwd = payload["cwd"] as? String ?? cwd
                    if let stamp = payload["timestamp"] as? String { updated = parseISO(stamp) }
                }
                if topic == nil {
                    var candidates: [String] = []
                    if obj["type"] as? String == "event_msg", payload["type"] as? String == "user_message",
                       let text = payload["message"] as? String {
                        candidates = [text]
                    } else if obj["type"] as? String == "response_item", payload["type"] as? String == "message",
                              payload["role"] as? String == "user" {
                        candidates = [textContent(payload["content"])]
                    }
                    for candidate in candidates {
                        if isBoilerplatePrompt(candidate) { sawApprovalPrompt = true; continue }
                        if let found = topicText(candidate) { topic = found; break }
                    }
                }
                if id != nil && topic != nil { break }
            }
            guard let id else { return nil }
            let title: String
            if let topic {
                title = truncated(topic, 80)
            } else if sawApprovalPrompt {
                let project = (cwd as NSString).lastPathComponent
                title = project.isEmpty ? "Codex approval review" : "Approval review · \(project)"
            } else {
                title = "Codex session \(id.suffix(6))"
            }
            return AISessionEntry(
                harness: "Codex", sessionID: id,
                title: title,
                directory: cwd, updated: updated,
                sizeBytes: fileSize(path), messageCount: nil,
                storagePath: path, resumeCommand: "codex resume \(id)",
                topic: topic)
        }
    }

    private nonisolated static func claudeCodeSessions() -> [AISessionEntry] {
        let root = NSHomeDirectory() + "/.claude/projects"
        return jsonlSessions(root: root, harness: "Claude Code") { lines, path in
            var id: String?
            var cwd = ""
            var updated: Date?
            var title: String?
            var topic: String?
            for line in lines {
                guard let obj = jsonObject(line) else { continue }
                if id == nil { id = obj["sessionId"] as? String }
                if let dir = obj["cwd"] as? String, !dir.isEmpty { cwd = dir }
                if let stamp = obj["timestamp"] as? String { updated = parseISO(stamp) }
                if obj["type"] as? String == "custom-title", let custom = obj["customTitle"] as? String, !custom.isEmpty {
                    title = custom
                }
                if topic == nil, obj["type"] as? String == "user",
                   let message = obj["message"] as? [String: Any] {
                    topic = topicText(textContent(message["content"]))
                }
            }
            guard let id else { return nil }
            if title == nil, let topic { title = truncated(topic, 80) }
            return AISessionEntry(
                harness: "Claude Code", sessionID: id,
                title: title ?? "Claude Code session \(id.suffix(6))",
                directory: cwd, updated: updated,
                sizeBytes: fileSize(path), messageCount: nil,
                storagePath: path, resumeCommand: "claude --resume \(id)",
                topic: topic)
        }
    }

    private nonisolated static func jsonlSessions(
        root: String, harness: String,
        parse: ([String], String) -> AISessionEntry?
    ) -> [AISessionEntry] {
        guard let enumerator = FileManager.default.enumerator(atPath: root) else { return [] }
        var files: [String] = []
        for case let file as String in enumerator where file.hasSuffix(".jsonl") {
            files.append((root as NSString).appendingPathComponent(file))
        }
        var results: [AISessionEntry] = []
        for path in files {
            if let entry = parse(headLines(path), path) { results.append(entry) }
        }
        return results
    }

    private nonisolated static func continueSessions() -> [AISessionEntry] {
        let path = NSHomeDirectory() + "/.continue/sessions/sessions.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return array.compactMap { obj in
            guard let id = continueID(obj) else { return nil }
            return AISessionEntry(
                harness: "Continue", sessionID: id,
                title: (obj["title"] as? String) ?? (obj["name"] as? String) ?? "Continue session \(id.suffix(6))",
                directory: (obj["cwd"] as? String) ?? (obj["directory"] as? String) ?? (obj["folder"] as? String) ?? "",
                updated: flexibleDate(obj["updatedAt"] ?? obj["timestamp"] ?? obj["date"] ?? obj["createdAt"]),
                sizeBytes: nil, messageCount: nil,
                storagePath: path, resumeCommand: nil,
                topic: ((obj["topic"] as? String) ?? (obj["summary"] as? String) ?? (obj["firstMessage"] as? String)).flatMap { topicText($0) })
        }
    }

    private nonisolated static func continueID(_ obj: [String: Any]) -> String? {
        (obj["id"] as? String) ?? (obj["sessionId"] as? String) ?? (obj["name"] as? String)
    }

    // MARK: Helpers

    /// Runs a process, draining stdout before waiting (pipe-deadlock safe).
    private nonisolated static func runProcess(_ path: String, _ args: [String]) -> (Int32, String) {
        let process = Process()
        process.launchPath = path
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private nonisolated static func headLines(_ path: String, maxBytes: UInt = 262_144, maxLines: Int = 300) -> [String] {
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: Int(maxBytes))) ?? Data()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(maxLines).map(String.init)
    }

    private nonisolated static func jsonObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private nonisolated static func textContent(_ value: Any?) -> String {
        if let string = value as? String { return string }
        if let array = value as? [[String: Any]] {
            return array.compactMap { $0["text"] as? String }.joined(separator: " ")
        }
        return ""
    }

    /// Extracts the plain "text" field from a stored message/part JSON blob.
    private nonisolated static func textField(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return dict["text"] as? String
    }

    /// Harness-injected prompts that say nothing about the user's actual task
    /// (Codex approval transcripts, environment context, retained-instruction
    /// headers, system reminders) — skipped when looking for a session topic.
    private nonisolated static func isBoilerplatePrompt(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = [
            "<environment_context>", "<state_environment", "<permissions instructions>",
            "<codex_apps_client_time_context>", "<system-reminder>",
            "The following is the Codex agent history",
            "You are judging one planned",
            ">>> RETAINED USER INSTRUCTIONS",
        ]
        return prefixes.contains { text.hasPrefix($0) }
    }

    /// First meaningful line(s) of a user prompt, whitespace-collapsed — the
    /// "what was this about" snippet shown under each session title.
    private nonisolated static func topicText(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBoilerplatePrompt(text) else { return nil }
        // Strip simple leading XML wrapper tags, e.g. <user_instructions>…</…>
        while text.hasPrefix("<"), let close = text.firstIndex(of: ">"),
              text.distance(from: text.startIndex, to: close) < 90 {
            let tag = text[text.index(after: text.startIndex)..<close]
            guard !tag.isEmpty, tag.allSatisfy({ $0.isLetter || $0 == "_" || $0 == "-" }) else { break }
            text = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return nil }
        let meaningful = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("<")
                    && !line.hasPrefix(">>>")
                    && !line.lowercased().hasPrefix("# agents")
            }
        guard !meaningful.isEmpty else { return nil }
        return truncated(meaningful.prefix(2).joined(separator: " "), 180)
    }

    private nonisolated static func truncated(_ text: String, _ max: Int) -> String {
        text.count > max ? String(text.prefix(max)) + "…" : text
    }

    private nonisolated static func fileSize(_ path: String) -> UInt64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return nil }
        return size.uint64Value
    }

    private nonisolated static func parseISO(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    private nonisolated static func flexibleDate(_ value: Any?) -> Date? {
        if let number = value as? NSNumber {
            let raw = number.doubleValue
            return raw > 1e12 ? Date(timeIntervalSince1970: raw / 1000)
                : raw > 1e9 ? Date(timeIntervalSince1970: raw) : nil
        }
        if let string = value as? String {
            if let date = parseISO(string) { return date }
            if let raw = Double(string) {
                return raw > 1e12 ? Date(timeIntervalSince1970: raw / 1000)
                    : raw > 1e9 ? Date(timeIntervalSince1970: raw) : nil
            }
        }
        return nil
    }
}

struct AISessionsView: View {
    @ObservedObject var module: AISessionsModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Filter by title, project or harness…", text: $module.query)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .disabled(module.scanning)
                Button(module.scanning ? "Scanning…" : "Refresh") { module.scan() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(module.scanning)
                if module.scanning { ProgressView().controlSize(.small) }
            }
            Text(module.status)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if module.filteredSessions.isEmpty && !module.scanning {
                Text(module.scannedAt == nil
                     ? "No results yet — press Refresh to scan session stores."
                     : module.query.isEmpty ? "No AI sessions found." : "No sessions match the filter.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            NativeScroll(height: 300) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(harnessGroups, id: \.harness) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text(group.harness)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("\(group.entries.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.09)))
                                if group.fileBytes > 0 {
                                    Text("\(fmt(group.fileBytes)) in files")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            ForEach(group.entries) { entry in
                                sessionRow(entry)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }

            if let scannedAt = module.scannedAt {
                Text("Scanned \(scannedAt.formatted(date: .abbreviated, time: .shortened)) · file sessions delete to Trash; OpenCode sessions delete permanently via its CLI.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private struct HarnessGroup: Identifiable {
        let harness: String
        let entries: [AISessionEntry]
        var id: String { harness }
        var fileBytes: UInt64 { entries.reduce(0) { $0 + ($1.sizeBytes ?? 0) } }
    }

    private var harnessGroups: [HarnessGroup] {
        let order = ["OpenCode", "Codex", "Claude Code", "Continue"]
        let grouped = Dictionary(grouping: module.filteredSessions, by: { $0.harness })
        return order.compactMap { harness in
            guard let entries = grouped[harness] else { return nil }
            let sorted = entries.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
            return HarnessGroup(harness: harness, entries: sorted)
        }
    }

    private func sessionRow(_ entry: AISessionEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: harnessSymbol(entry.harness))
                    .font(.system(size: 12))
                    .foregroundStyle(harnessColor(entry.harness))
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Text(entry.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(entry.directory)
                    if let topic = entry.topic, !topic.isEmpty, topic != entry.title {
                        Text(topic)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(topic)
                    }
                }
                Spacer(minLength: 8)
            }
            HStack(spacing: 6) {
                if entry.resumeCommand != nil {
                    Button("Copy Resume Cmd") { module.copyResumeCommand(entry) }
                        .help("Copy the terminal command that reopens this session")
                        .accessibilityLabel("Copy resume command for \(entry.title)")
                }
                Button("Finder") { module.reveal(entry) }
                    .help("Show this session's storage in Finder")
                    .accessibilityLabel("Reveal \(entry.title) in Finder")
                Spacer(minLength: 8)
                Button("Delete") { module.delete(entry) }
                    .foregroundStyle(.red)
                    .help(entry.harness == "OpenCode" ? "Delete permanently via opencode session delete" : "Move this session file to Trash")
                    .accessibilityLabel("Delete \(entry.title)")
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

    private func harnessSymbol(_ harness: String) -> String {
        switch harness {
        case "OpenCode": return "chevron.left.forwardslash.chevron.right"
        case "Codex": return "terminal.fill"
        case "Claude Code": return "sparkles"
        default: return "bubble.left.and.text.bubble.right.fill"
        }
    }

    private func harnessColor(_ harness: String) -> Color {
        switch harness {
        case "OpenCode": return .orange
        case "Codex": return .blue
        case "Claude Code": return .purple
        default: return .teal
        }
    }

    private func fmt(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
