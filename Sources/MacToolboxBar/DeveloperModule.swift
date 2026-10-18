import Foundation
import SwiftUI

@MainActor
final class DeveloperToolsModule: Module, ObservableObject {
    let id = "dev.tools"
    let title = "Developer Tools"
    let symbol = "wrench.and.screwdriver"
    let defaultPresets: Set<Preset> = [.developer]
    var menuBarTitle: String { "" }

    @Published var output: String = ""
    @Published var workingDirectory: String = NSHomeDirectory()

    var view: AnyView { AnyView(DeveloperToolsView(module: self)) }

    func commands() -> [Command] {
        [
            Command(title: "Flush DNS", keywords: ["dns", "flush"]) { [weak self] in self?.flushDNS() },
            Command(title: "Docker PS", keywords: ["docker"]) { [weak self] in self?.run(command: "docker", args: ["ps"]) }
        ]
    }
    func start() {}
    func stop() {}

    func run(command: String, args: [String]) {
        let dir = workingDirectory
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.currentDirectoryPath = dir
            p.launchPath = "/usr/bin/env"
            p.arguments = [command] + args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            do { try p.run(); p.waitUntilExit() } catch {
                DispatchQueue.main.async { self?.output = "Error: \(error)" }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8) ?? ""
            DispatchQueue.main.async { self?.output = text.isEmpty ? "(no output)" : text }
        }
    }

    func flushDNS() {
        run(command: "dscacheutil", args: ["-flushcache"])
        run(command: "killall", args: ["-HUP", "mDNSResponder"])
    }

    func openHosts() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/etc/hosts"))
    }

    func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let url = panel.url {
            workingDirectory = url.path
        }
    }
}

struct DeveloperToolsView: View {
    @ObservedObject var module: DeveloperToolsModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Commands run inside the folder below. Git Status and Docker PS use it as their working directory.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Working directory", text: $module.workingDirectory)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                Button("Choose…") { module.chooseDirectory() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            FlowLayout(spacing: 8) {
                Button("Docker PS") { module.run(command: "docker", args: ["ps"]) }
                    .help("docker ps — lists running containers")
                Button("Git Status") { module.run(command: "git", args: ["status", "--short"]) }
                    .help("git status --short — changes in the working folder")
                Button("Flush DNS") { module.flushDNS() }
                    .help("Clears the DNS resolver cache (safe maintenance)")
                Button("Hosts File") { module.openHosts() }
                    .help("Opens /etc/hosts in your default editor")
            }
            .buttonStyle(.bordered)
            NativeScroll(height: 120) {
                Text(module.output.isEmpty ? "Output appears here." : module.output)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
                    .padding(8)
            }
            .frame(height: 120)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
        }
    }
}

@MainActor
final class GenericModule: Module, ObservableObject {
    let id: String
    let title: String
    let symbol: String
    let defaultPresets: Set<Preset>
    let details: String
    var menuBarTitle: String { "" }
    @Published var note: String

    init(id: String, title: String, symbol: String, presets: Set<Preset>, details: String = "Coming soon.") {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.defaultPresets = presets
        self.details = details
        self.note = details
    }

    var info: String { details }
    var view: AnyView { AnyView(GenericModuleView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}
}

struct GenericModuleView: View {
    @ObservedObject var module: GenericModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(module.note)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(module.actionTitle) { module.performAction() }
                .buttonStyle(.bordered)
        }
    }
}

extension GenericModule {
    var actionTitle: String {
        switch id {
        case "launcher": return "Open File, App or Folder"
        case "startup.largefiles": return "Open Login Items"
        case "menu.hider": return "Open Menu Bar Settings"
        case "automation": return "Open Automator"
        case "ai.quickactions": return "Copy Text to Work With"
        case "version.switcher": return "Check Active Versions"
        case "ssh.shortcuts": return "Open SSH Config"
        case "plugins": return "Open App Folder"
        default: return "Open Related Tool"
        }
    }

    @MainActor
    func performAction() {
        switch id {
        case "launcher":
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            panel.canChooseDirectories = true
            panel.prompt = "Open"
            if panel.runModal() == .OK, let url = panel.url {
                NSWorkspace.shared.open(url)
                note = "Opened: \(url.lastPathComponent)"
            }
        case "startup.largefiles":
            if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            note = "Opened Login Items settings."
        case "menu.hider":
            if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            note = "Opened Control Center / Menu Bar settings."
        case "automation":
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Automator.app"))
            note = "Opened Automator."
        case "ai.quickactions":
            let pb = NSPasteboard.general
            let text = pb.string(forType: .string) ?? ""
            note = text.isEmpty
                ? "Clipboard is empty — copy some text first."
                : "Clipboard has \(text.count) characters. Paste it into your AI tool of choice."
        case "version.switcher":
            note = "Checking versions…"
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let out = GenericModule.shell("node --version 2>/dev/null; python3 --version 2>/dev/null; java -version 2>&1 | head -1")
                DispatchQueue.main.async {
                    self?.note = out.isEmpty ? "No Node, Python or Java found on PATH." : out
                }
            }
        case "ssh.shortcuts":
            let path = NSHomeDirectory() + "/.ssh/config"
            if FileManager.default.fileExists(atPath: path) {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
                note = "Opened ~/.ssh/config"
            } else {
                note = "No ~/.ssh/config found. Create one to manage hosts."
            }
        case "plugins":
            // Open the folder containing the .app bundle — the project folder when
            // running from source, or the install location otherwise.
            let folder = Bundle.main.bundleURL.deletingLastPathComponent()
            NSWorkspace.shared.open(folder)
            note = "Opened \(folder.lastPathComponent)."
        default:
            note = "\(title): no action wired up yet."
        }
    }

    static func shell(_ command: String) -> String {
        let p = Process()
        p.launchPath = "/bin/zsh"
        p.arguments = ["-lc", command]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
