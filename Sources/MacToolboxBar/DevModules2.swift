import AppKit
import Foundation
import SwiftUI

// MARK: - Git dashboard

struct GitRepoInfo: Identifiable {
    let id: String
    let name: String
    let path: String
    let branch: String
    let dirty: Int
    let lastCommit: String
}

@MainActor
final class GitDashboardModule: Module, ObservableObject {
    let id = "dev.git"
    let title = "Git Dashboard"
    let symbol = "arrow.triangle.branch"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var repos: [GitRepoInfo] = []
    @Published var status: String = ""
    @Published var fetchOutput: String = ""

    var view: AnyView { AnyView(GitDashboardView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    private static let scanCommand = """
    find "$HOME/Projects" -maxdepth 3 -type d -name .git -prune 2>/dev/null | while read -r g; do \
      d=$(dirname "$g"); \
      b=$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null); \
      dirty=$(git -C "$d" status --porcelain 2>/dev/null | wc -l | tr -d ' '); \
      last=$(git -C "$d" log -1 --format='%h %s' 2>/dev/null); \
      echo "$d|$b|$dirty|$last"; \
    done
    """

    func refresh() {
        status = "Scanning ~/Projects…"
        ShellRunner.run(Self.scanCommand) { [weak self] out in
            guard let self else { return }
            var list: [GitRepoInfo] = []
            for line in out.split(separator: "\n") {
                let parts = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
                guard parts.count >= 4 else { continue }
                let path = String(parts[0])
                let branch = String(parts[1])
                let dirty = Int(parts[2]) ?? 0
                let last = String(parts[3])
                list.append(GitRepoInfo(
                    id: path,
                    name: (path as NSString).lastPathComponent,
                    path: path,
                    branch: branch.isEmpty ? "?" : branch,
                    dirty: dirty,
                    lastCommit: last
                ))
            }
            self.repos = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            self.status = list.isEmpty ? "No git repos found under ~/Projects." : ""
        }
    }

    func fetchAll() {
        status = "Fetching all repos…"
        let cmd = Self.scanCommand + "\n" + """
        find "$HOME/Projects" -maxdepth 3 -type d -name .git -prune 2>/dev/null | while read -r g; do \
          d=$(dirname "$g"); echo "== $d"; git -C "$d" fetch --all --prune 2>&1 | head -5; \
        done
        """
        ShellRunner.run(cmd) { [weak self] out in
            guard let self else { return }
            self.fetchOutput = out
            self.status = "Fetch complete."
            self.refresh()
        }
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }
}

struct GitDashboardView: View {
    @ObservedObject var module: GitDashboardModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NativeScroll(height: 190) {
                VStack(spacing: 6) {
                    if module.repos.isEmpty {
                        Text(module.status.isEmpty ? "No repos." : module.status)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(8)
                    } else {
                        ForEach(module.repos) { repo in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(repo.name).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                                        Text(repo.branch)
                                            .font(.system(size: 9.5))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                            .foregroundStyle(Color.accentColor)
                                        if repo.dirty > 0 {
                                            Text("\(repo.dirty) changed")
                                                .font(.system(size: 9.5))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.orange.opacity(0.16)))
                                                .foregroundStyle(Color.orange)
                                        }
                                    }
                                    Text(repo.lastCommit.isEmpty ? "no commits" : repo.lastCommit)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Button("Reveal") { module.reveal(repo.path) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: 190)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))

            HStack(spacing: 8) {
                Button("Refresh") { module.refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Fetch All") { module.fetchAll() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                if !module.status.isEmpty && !module.repos.isEmpty {
                    Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - JSON tools

@MainActor
final class JSONToolsModule: Module, ObservableObject {
    let id = "dev.json"
    let title = "JSON Tools"
    let symbol = "curlybraces.square"
    let defaultPresets: Set<Preset> = [.developer]
    var menuBarTitle: String { "" }

    @Published var input: String = ""
    @Published var output: String = ""
    @Published var status: String = ""

    var view: AnyView { AnyView(JSONToolsView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func format(minified: Bool) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            status = "Nothing to process."
            return
        }
        do {
            let object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
            let options: JSONSerialization.WritingOptions = minified ? [.sortedKeys] : [.prettyPrinted, .sortedKeys]
            let data = try JSONSerialization.data(withJSONObject: object, options: options)
            output = String(data: data, encoding: .utf8) ?? ""
            status = minified ? "Minified ✓" : "Formatted ✓"
        } catch {
            status = "Invalid JSON: \(error.localizedDescription)"
        }
    }

    func fromClipboard() {
        if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
            input = text
            status = "Pulled \(text.count) characters from clipboard."
        } else {
            status = "Clipboard has no text."
        }
    }

    func copyResult() {
        guard !output.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(output, forType: .string)
        status = "Result copied."
    }
}

struct JSONToolsView: View {
    @ObservedObject var module: JSONToolsModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $module.input)
                .font(.system(size: 11, design: .monospaced))
                .frame(height: 80)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
            FlowLayout(spacing: 8) {
                Button("Format") { module.format(minified: false) }
                Button("Minify") { module.format(minified: true) }
                Button("From Clipboard") { module.fromClipboard() }
                Button("Copy Result") { module.copyResult() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            if !module.output.isEmpty {
                NativeScroll(height: 90) {
                    Text(module.output)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(height: 90)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            }
        }
    }
}

// MARK: - Docker

struct DockerContainer: Identifiable {
    let id: String
    let name: String
    let status: String
    var isRunning: Bool { status.lowercased().hasPrefix("up") }
}

@MainActor
final class DockerModule: Module, ObservableObject {
    let id = "dev.docker"
    let title = "Docker"
    let symbol = "shippingbox"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var containers: [DockerContainer] = []
    @Published var status: String = ""
    @Published var output: String = ""

    var view: AnyView { AnyView(DockerView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    func refresh() {
        status = "Listing containers…"
        ShellRunner.run("docker ps -a --format '{{.Names}}|{{.Status}}' 2>&1 | head -30") { [weak self] out in
            guard let self else { return }
            if out.contains("command not found") || out.contains("Cannot connect") {
                self.status = out.contains("command not found") ? "Docker CLI not installed." : "Docker daemon not running."
                self.containers = []
                return
            }
            var list: [DockerContainer] = []
            for line in out.split(separator: "\n") {
                let parts = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else { continue }
                let name = String(parts[0])
                list.append(DockerContainer(id: name, name: name, status: String(parts[1])))
            }
            self.containers = list
            self.status = list.isEmpty ? "No containers." : ""
        }
    }

    func start(_ name: String) {
        status = "Starting \(name)…"
        ShellRunner.run("docker start \(ShellRunner.quote(name)) 2>&1") { [weak self] out in
            self?.output = out
            self?.refresh()
        }
    }

    func stop(_ name: String) {
        status = "Stopping \(name)…"
        ShellRunner.run("docker stop \(ShellRunner.quote(name)) 2>&1") { [weak self] out in
            self?.output = out
            self?.refresh()
        }
    }

    func pruneImages() {
        LongRunningTasks.shared.begin(id: "docker.prune", label: "Pruning Docker images")
        status = "Pruning unused images…"
        ShellRunner.run("docker image prune -f 2>&1") { [weak self] out in
            self?.output = out
            self?.status = ""
            let reclaimed = out.split(separator: "\n").first(where: { $0.contains("reclaimed") }).map(String.init)
            LongRunningTasks.shared.end(id: "docker.prune", notifyTitle: "Docker prune finished", notifyBody: reclaimed ?? "Unused Docker images pruned.")
        }
    }
}

struct DockerView: View {
    @ObservedObject var module: DockerModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NativeScroll(height: 150) {
                VStack(spacing: 6) {
                    if module.containers.isEmpty {
                        Text(module.status.isEmpty ? "No containers." : module.status)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(8)
                    } else {
                        ForEach(module.containers) { c in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(c.isRunning ? Color.green : Color.secondary.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.name).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                                    Text(c.status).font(.system(size: 9.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                if c.isRunning {
                                    Button("Stop") { module.stop(c.name) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                } else {
                                    Button("Start") { module.start(c.name) }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: 150)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))

            HStack(spacing: 8) {
                Button("Refresh") { module.refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Prune Images") { module.pruneImages() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                if !module.output.isEmpty {
                    Text(module.output.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
