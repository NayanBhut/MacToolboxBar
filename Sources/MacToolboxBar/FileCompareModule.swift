import AppKit
import Foundation
import SwiftUI

struct FileComparison: Sendable {
    let summary: String
    let output: String
    let limited: Bool
}
enum FileCompareEngine {
    static func compare(_ left: String, _ right: String, ignoreWhitespace: Bool) throws -> FileComparison {
        let first = try FileStamp.read(left); let second = try FileStamp.read(right)
        guard first.size <= 8_388_608, second.size <= 8_388_608 else { throw FileToolError("Compare accepts files up to 8 MiB each. Use checksum verification for larger files.") }
        var args = ["-u", "-L", "Left", "-L", "Right"]
        if ignoreWhitespace { args.append("-w") }
        args += ["--", left, right]
        let result = DiagnosticCommand.run("/usr/bin/diff", args, timeout: 8)
        guard !result.timedOut, [0, 1].contains(result.exitCode) else { throw FileToolError(result.output.isEmpty ? "File comparison failed." : result.output) }
        guard try first == FileStamp.read(left), try second == FileStamp.read(right) else { throw FileToolError("A file changed during comparison. Compare again.") }
        let limited = result.output.contains("[Output limited")
        return FileComparison(summary: result.exitCode == 0 ? (ignoreWhitespace ? "No differences under the whitespace-ignore rule." : "Files are identical.") : "Files differ.\(limited ? " Showing a bounded preview." : "")",
                              output: result.output.isEmpty ? "No differences." : result.output, limited: limited)
    }
}
@MainActor final class FileCompareModule: Module, ObservableObject {
    let id = "dev.filecompare"
    let title = "File Compare"
    let symbol = "doc.on.doc"
    let info = "Read-only unified comparison inspired by Meld. Shows text changes or a binary-difference notice; never merges or overwrites either file."
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var left = "" { didSet { invalidate() } }
    @Published var right = "" { didSet { invalidate() } }
    @Published var ignoreWhitespace = false { didSet { invalidate() } }
    let job = ToolJob<FileComparison>()
    var view: AnyView { AnyView(FileCompareView(module: self, job: job)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() { job.cancel() }
    private func invalidate() { job.cancel(); job.result = nil; job.status = "Choose inputs, then compare." }
    func compare() {
        let left = FileToolSupport.path(left); let right = FileToolSupport.path(right); let ignore = ignoreWhitespace
        job.run { try FileCompareEngine.compare(left, right, ignoreWhitespace: ignore) }
    }
}
struct FileCompareView: View {
    @ObservedObject var module: FileCompareModule
    @ObservedObject var job: ToolJob<FileComparison>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            pathRow("Left file", path: $module.left)
            pathRow("Right file", path: $module.right)
            Toggle("Ignore whitespace differences", isOn: $module.ignoreWhitespace).font(.caption).disabled(job.running)
            FlowLayout {
                Button("Compare Files") { module.compare() }.disabled(job.running || module.left.isEmpty || module.right.isEmpty)
                if job.running { Button("Cancel") { job.cancel() } }
                Button("Copy Diff") { if let result = job.result { FileToolSupport.copy(result.output) } }.disabled(job.result == nil || job.running)
            }.buttonStyle(.bordered).controlSize(.small)
            Text(job.result?.summary ?? job.status).font(.caption).fixedSize(horizontal: false, vertical: true)
            if let result = job.result {
                NativeScroll(height: 250) {
                    Text(result.output).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("8 MiB per file, 8-second time limit, 256 KiB output cap. Whitespace-ignore mode uses the system diff tool's rules.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func pathRow(_ label: String, path: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption)
            HStack {
                TextField(label, text: path).textFieldStyle(.roundedBorder)
                Button("Choose…") { if let value = FileToolSupport.choose().first { path.wrappedValue = value } }.fixedSize()
            }
        }.disabled(job.running)
    }
}
