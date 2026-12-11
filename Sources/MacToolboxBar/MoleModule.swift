import AppKit
import Foundation
import SwiftUI

@MainActor
final class MoleCleanerModule: Module, ObservableObject {
    let id = "cleaner.mole"
    let title = "Mole Cleaner"
    let symbol = "sparkles"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var output: String = ""
    @Published var status: String = ""

    var view: AnyView { AnyView(MoleCleanerView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func dryRun() {
        LongRunningTasks.shared.begin(id: "mole.dryrun", label: "Mole dry run")
        status = "Running Mole dry run..."
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.launchPath = "/opt/homebrew/bin/mo"
            p.arguments = ["clean", "--dry-run"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            do { try p.run() } catch {
                DispatchQueue.main.async {
                    self?.status = "Error: \(error)"
                    LongRunningTasks.shared.end(id: "mole.dryrun", notifyTitle: "Mole dry run failed", notifyBody: "\(error)")
                }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            DispatchQueue.main.async {
                self?.output = text.isEmpty ? "(no output)" : text
                self?.status = "Dry run complete. Nothing was deleted."
                LongRunningTasks.shared.end(id: "mole.dryrun", notifyTitle: "Mole dry run complete", notifyBody: "Nothing was deleted — review the output in the card.")
            }
        }
    }

    func openCleanInTerminal() {
        let script = "tell application \"Terminal\" to do script \"mo clean\""
        let p = Process()
        p.launchPath = "/usr/bin/osascript"
        p.arguments = ["-e", script]
        try? p.run()
    }
}

struct MoleCleanerView: View {
    @ObservedObject var module: MoleCleanerModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout {
                Button("Dry Run") { module.dryRun() }
                Button("Clean in Terminal") { module.openCleanInTerminal() }
            }
            .buttonStyle(.bordered)
            if !module.status.isEmpty { Text(module.status).font(.caption).foregroundStyle(.secondary) }
            NativeScroll(height: 120) {
                Text(module.output.isEmpty ? "Click Dry Run to preview files Mole would clean." : module.output)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(8)
            }
            .frame(height: 120)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
        }
    }
}
