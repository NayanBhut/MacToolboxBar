import Foundation

struct InspectionHistoryEntry: Identifiable, Codable, Sendable {
    let id: UUID
    let date: Date
    let request: InspectionRequest
    let report: InspectionReport
}

enum InspectionArchive {
    private static let queue = DispatchQueue(label: "MacToolbox.inspection-history", qos: .utility)
    static func bounded(_ entries: [InspectionHistoryEntry]) -> [InspectionHistoryEntry] {
        var bytes = 2 // JSON array delimiters, plus one separator per entry below.
        return Array(entries.prefix(10)).filter { entry in
            let size = (try? JSONEncoder().encode(entry).count) ?? 2_000_001
            guard bytes + size + 1 <= 2_000_000 else { return false }
            bytes += size + 1; return true
        }
    }
    static func file(id: String) throws -> URL {
        try InspectionSupport.storageDirectory().appendingPathComponent("history-" + id.filter { $0.isLetter || $0.isNumber || $0 == "." } + ".json")
    }
    static func load(id: String) -> [InspectionHistoryEntry] {
        guard let url = try? file(id: id), let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_000_000,
              let data = try? Data(contentsOf: url), let entries = try? JSONDecoder().decode([InspectionHistoryEntry].self, from: data) else { return [] }
        return bounded(entries)
    }
    static func enqueue(id: String, entries: [InspectionHistoryEntry]?, completion: (@Sendable (String?) -> Void)? = nil) {
        queue.async {
            do {
                let url = try file(id: id)
                if let entries {
                    let data = try JSONEncoder().encode(bounded(entries))
                    try data.write(to: url, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                } else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                completion?(nil)
            } catch { completion?(error.localizedDescription) }
        }
    }
    static func comparison(_ old: InspectionReport, _ new: InspectionReport) -> String {
        let oldSections = Dictionary(old.sections.map { ($0.title, $0.text) }, uniquingKeysWith: { _, last in last })
        let newSections = Dictionary(new.sections.map { ($0.title, $0.text) }, uniquingKeysWith: { _, last in last })
        var changes: [String] = []
        if old.summary != new.summary { changes.append("Summary\nBefore: \(old.summary)\nAfter: \(new.summary)") }
        for key in Set(oldSections.keys).union(newSections.keys).sorted() where oldSections[key] != newSections[key] {
            changes.append("\(key)\nBefore:\n\(oldSections[key] ?? "Not collected")\n\nAfter:\n\(newSections[key] ?? "Not collected")")
        }
        if old.warnings != new.warnings { changes.append("Notices\nBefore: \(old.warnings.joined(separator: "; "))\nAfter: \(new.warnings.joined(separator: "; "))") }
        return changes.isEmpty ? "No report text changed. This compares recorded values, not proof of a system change." : changes.joined(separator: "\n\n")
    }
}
