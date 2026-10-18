import AppKit
import Foundation
import SwiftUI

enum TextTransform: String, CaseIterable, Identifiable, Sendable {
    case trim = "Trim Each Line"
    case unique = "Remove Duplicate Lines"
    case sort = "Sort Lines"
    case csvJSON = "CSV → JSON"
    case jsonCSV = "JSON → CSV"
    case jsonLines = "Lines → JSON Array"
    case jsonPretty = "Format JSON"
    var id: String { rawValue }
}
enum TextWorkbench {
    static let byteLimit = 1_048_576
    static func csvRows(_ text: String) throws -> [[String]] {
        let chars = Array(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        var rows: [[String]] = []; var row: [String] = []; var field = ""
        var quoted = false; var afterQuote = false; var index = 0
        while index < chars.count {
            let char = chars[index]
            if quoted {
                if char == "\"" {
                    if index + 1 < chars.count, chars[index + 1] == "\"" { field.append("\""); index += 1 }
                    else { quoted = false; afterQuote = true }
                } else { field.append(char) }
            } else if char == "," {
                row.append(field); field = ""; afterQuote = false
            } else if char == "\n" || char == "\r\n" || char == "\r" {
                row.append(field); rows.append(row); row = []; field = ""; afterQuote = false
            } else if char == "\"", field.isEmpty, !afterQuote { quoted = true }
            else {
                guard !afterQuote, char != "\"" else { throw FileToolError("Malformed CSV: unexpected text outside a quoted field.") }
                field.append(char)
            }
            index += 1
        }
        guard !quoted else { throw FileToolError("Malformed CSV: unterminated quoted field.") }
        if !field.isEmpty || !row.isEmpty || afterQuote { row.append(field); rows.append(row) }
        return rows
    }
    static func csvCell(_ value: String) -> String {
        // Neutralize spreadsheet formulas when exporting text fields.
        let first = value.drop(while: { $0.isWhitespace }).first
        let safe = first.map { ["=", "+", "-", "@"].contains($0) } == true ? "'" + value : value
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    static func transform(_ input: String, using operation: TextTransform) throws -> String {
        guard input.utf8.count <= byteLimit else { throw FileToolError("Input is limited to 1 MiB.") }
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var output: String
        switch operation {
        case .trim: output = lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        case .sort: output = lines.sorted().joined(separator: "\n")
        case .unique:
            var seen: Set<String> = []
            output = lines.filter { seen.insert($0).inserted }.joined(separator: "\n")
        case .jsonLines:
            output = String(decoding: try JSONSerialization.data(withJSONObject: lines, options: [.prettyPrinted, .fragmentsAllowed]), as: UTF8.self)
        case .jsonPretty:
            let value = try JSONSerialization.jsonObject(with: Data(input.utf8), options: [.fragmentsAllowed])
            output = String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]), as: UTF8.self)
        case .csvJSON:
            let rows = try csvRows(input)
            guard let headers = rows.first, !headers.isEmpty, headers.allSatisfy({ !$0.isEmpty }), Set(headers).count == headers.count else { throw FileToolError("CSV needs nonempty, unique column headers.") }
            guard rows.dropFirst().allSatisfy({ $0.count == headers.count }) else { throw FileToolError("CSV rows must have the same number of fields as the header.") }
            let value = rows.dropFirst().map { Dictionary(uniqueKeysWithValues: zip(headers, $0)) }
            output = String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
        case .jsonCSV:
            let raw = try JSONSerialization.jsonObject(with: Data(input.utf8))
            guard let rows = raw as? [[String: Any]] else { throw FileToolError("Use a JSON array of objects for CSV export.") }
            let headers = Set(rows.flatMap(\.keys)).sorted()
            guard !headers.isEmpty else { throw FileToolError("JSON has no columns to export.") }
            func value(_ item: Any?) throws -> String {
                guard let item, !(item is NSNull) else { return "" }
                if let text = item as? String { return text }
                return String(decoding: try JSONSerialization.data(withJSONObject: item, options: [.fragmentsAllowed, .sortedKeys]), as: UTF8.self)
            }
            let cells = try rows.map { row in try headers.map { try csvCell(value(row[$0])) }.joined(separator: ",") }
            output = ([headers.map(csvCell).joined(separator: ",")] + cells).joined(separator: "\r\n")
        }
        guard output.utf8.count <= 4 * byteLimit else { throw FileToolError("Transformed output exceeds the 4 MiB limit.") }
        return output
    }
}
@MainActor final class TextWorkbenchModule: Module, ObservableObject {
    let id = "ai.quickactions"
    let title = "Text Workbench"
    let symbol = "text.badge.gearshape"
    let info = "Offline clipboard transformations inspired by PowerToys Advanced Paste. Convert CSV and JSON, clean and deduplicate lines. Input and output stay in memory."
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var input = "" { didSet { invalidate() } }
    @Published var operation: TextTransform = .trim { didSet { invalidate() } }
    @Published var privateOutput = true
    let job = ToolJob<String>()
    var view: AnyView { AnyView(TextWorkbenchView(module: self, job: job)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() { job.cancel() }
    private func invalidate() { job.cancel(); job.result = nil; job.status = "Ready to transform." }
    func transform() {
        let input = input; let operation = operation
        job.run { try TextWorkbench.transform(input, using: operation) }
    }
    func useClipboard() {
        let pb = NSPasteboard.general
        if !(pb.types ?? []).map(\.rawValue).allSatisfy({ !ClipboardModule.privateTypes.contains($0) }) { privateOutput = true }
        input = pb.string(forType: .string) ?? ""
        job.result = nil
    }
}
struct TextWorkbenchView: View {
    @ObservedObject var module: TextWorkbenchModule
    @ObservedObject var job: ToolJob<String>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $module.input).font(.system(size: 11, design: .monospaced)).frame(height: 120).disabled(job.running)
                .accessibilityLabel("Text transformation input")
            Picker("Transform", selection: $module.operation) { ForEach(TextTransform.allCases) { Text($0.rawValue).tag($0) } }.disabled(job.running)
            FlowLayout {
                Button("Use Clipboard") { module.useClipboard() }.disabled(job.running)
                Button("Transform") { module.transform() }.disabled(job.running || module.input.isEmpty)
                Button("Copy Result") { if let output = job.result { FileToolSupport.copy(output, privateCopy: module.privateOutput) } }.disabled(job.result == nil || job.running)
                Button("Clear") { job.cancel(); job.result = nil; module.input = ""; module.privateOutput = true }
            }.buttonStyle(.bordered).controlSize(.small)
            Toggle("Mark copied result confidential", isOn: $module.privateOutput).font(.caption)
            Text(job.status).font(.caption).foregroundStyle(.secondary)
            if let output = job.result {
                NativeScroll(height: 180) {
                    Text(output).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("CSV uses a header row. Values import as strings; CSV export prefixes formula-like cells with an apostrophe. No AI or automatic paste is used.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
