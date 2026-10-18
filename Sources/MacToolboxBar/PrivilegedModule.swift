import Foundation
import SwiftUI

@MainActor
final class PrivilegedOpsModule: Module, ObservableObject {
    let id = "system.privileged"
    let title = "Privileged Operations"
    let symbol = "lock.shield"
    let defaultPresets: Set<Preset> = [.developer]
    var menuBarTitle: String { "" }
    @Published var output: String = ""

    var view: AnyView { AnyView(PrivilegedOpsView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func runAdmin(shell: String) {
        let script = "do shell script \"\(shell)\" with administrator privileges"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.launchPath = "/usr/bin/osascript"
            p.arguments = ["-e", script]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            do { try p.run() } catch {
                DispatchQueue.main.async { self?.output = "Error: \(error)" }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            DispatchQueue.main.async { self?.output = text.isEmpty ? "Done" : text }
        }
    }
}

struct PrivilegedOpsView: View {
    @ObservedObject var module: PrivilegedOpsModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("These may prompt for an administrator password.").font(.caption).foregroundStyle(.secondary)
            FlowLayout {
                Button("Flush DNS") { module.runAdmin(shell: "dscacheutil -flushcache; killall -HUP mDNSResponder") }
                Button("Purge Memory") { module.runAdmin(shell: "/usr/bin/purge") }
            }
            .buttonStyle(.bordered)
            if !module.output.isEmpty {
                Text(module.output).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
    }
}
