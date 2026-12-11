import AppKit
import Foundation
import SwiftUI

// MARK: - Network info

@MainActor
final class NetworkInfoModule: Module, ObservableObject {
    let id = "network.info"
    let title = "Network Info"
    let symbol = "wifi"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var wifi: String = "—"
    @Published var localIP: String = "—"
    @Published var publicIP: String = "…"
    @Published var status: String = ""

    var view: AnyView { AnyView(NetworkInfoView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { refresh() }
    func stop() {}

    private var autoTickCount = 0
    /// Shell jobs spawned by the current refresh (2–3). Without this guard a
    /// slow probe (`system_profiler`, curl) overlapped the next auto-tick and
    /// bursts of completions landed on the main thread during clicks.
    private var refreshJobsInFlight = 0

    var autoRefreshInterval: TimeInterval? { 30 }
    func autoRefreshTick() {
        // Public IP rarely changes and its curl takes a moment — check it on every
        // 5th heartbeat tick only; Wi-Fi state and local IP refresh every time.
        autoTickCount += 1
        refresh(includePublicIP: autoTickCount % 5 == 1)
    }

    func refresh(includePublicIP: Bool = true) {
        guard refreshJobsInFlight == 0 else { return }
        refreshJobsInFlight = includePublicIP ? 3 : 2
        // `networksetup -getairportnetwork` was removed on recent macOS — detect the Wi-Fi
        // port via ifconfig status, then try getsummary → system_profiler for the SSID.
        ShellRunner.run("""
        dev=$(networksetup -listallhardwareports | awk '/Wi-Fi/{getline; print $2; exit}')
        if [ -z "$dev" ]; then echo "wifi|No Wi-Fi hardware"; echo "ip|"; exit 0; fi
        ifstate=$(ifconfig "$dev" 2>/dev/null | awk '/status:/{print $2}')
        ip=$(ipconfig getifaddr "$dev" 2>/dev/null)
        if [ "$ifstate" != "active" ]; then echo "wifi|Not connected"; echo "ip|$ip"; exit 0; fi
        ssid=$(ipconfig getsummary "$dev" 2>/dev/null | awk -F ': ' '/ SSID : /{print $2; exit}')
        if [ -z "$ssid" ] || [ "$ssid" = "<redacted>" ]; then
          ssid=$(system_profiler SPAirPortDataType 2>/dev/null | awk -F: '/Current Network Information:/{getline; gsub(/^[ \\t]+|[ \\t]+$/,""); sub(/:$/,""); print; exit}')
        fi
        if [ -z "$ssid" ] || [ "$ssid" = "<redacted>" ]; then ssid="Connected — SSID redacted by macOS (grant Location services to reveal the name)"; fi
        echo "wifi|$ssid"
        echo "ip|$ip"
        """) { [weak self] out in
            guard let self else { return }
            for line in out.split(separator: "\n") {
                let parts = line.split(separator: "|", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let key = String(parts[0])
                let value = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if key == "wifi" { self.wifi = value.isEmpty ? "Not connected" : value }
                if key == "ip" { self.localIP = value.isEmpty ? "—" : value }
            }
            self.refreshJobsInFlight -= 1
        }
        // Fallback for non-Wi-Fi interfaces (Ethernet etc.)
        ShellRunner.run("ipconfig getifaddr en1 2>/dev/null; ipconfig getifaddr en0 2>/dev/null") { [weak self] out in
            guard let self else { return }
            self.refreshJobsInFlight -= 1
            guard self.localIP == "—" || self.localIP.isEmpty else { return }
            let ip = out.split(separator: "\n").map(String.init).first ?? ""
            if !ip.isEmpty { self.localIP = ip }
        }
        if includePublicIP {
            ShellRunner.run("curl -s --max-time 8 https://api.ipify.org") { [weak self] out in
                guard let self else { return }
                let ip = out.trimmingCharacters(in: .whitespacesAndNewlines)
                self.publicIP = ip.isEmpty ? "unavailable" : ip
                self.refreshJobsInFlight -= 1
                self.refreshJobsInFlight -= 1
            }
        }
    }

    func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        status = "Copied \(text)"
    }
}

struct NetworkInfoView: View {
    @ObservedObject var module: NetworkInfoModule

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Wi-Fi", module.wifi)
            row("Local IP", module.localIP)
            row("Public IP", module.publicIP)
            HStack {
                if !module.status.isEmpty {
                    Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh") { module.refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
            Button {
                module.copy(value)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .disabled(["—", "…", "", "unavailable"].contains(value))
            .help("Copy \(title.lowercased())")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

// MARK: - Speed test

@MainActor
final class SpeedTestModule: Module, ObservableObject {
    let id = "network.speed"
    let title = "Speed Test"
    let symbol = "speedometer"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var output: String = ""
    @Published var status: String = ""
    @Published var running = false
    @Published var history: [SpeedRecord] = SpeedTestStorage.load()

    var view: AnyView { AnyView(SpeedTestView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func run() {
        guard !running else { return }
        running = true
        LongRunningTasks.shared.begin(id: "network.speed", label: "Speed test running")
        status = "Running networkQuality… takes ~15 seconds."
        ShellRunner.run("/usr/bin/networkQuality -s 2>&1 | head -20") { [weak self] out in
            guard let self else { return }
            self.running = false
            self.output = out.trimmingCharacters(in: .whitespacesAndNewlines)
            self.status = self.output.isEmpty ? "No result — is networkQuality available on this macOS?" : ""
            var notifyBody = "Speed test finished — see the card for details."
            if self.output.contains("Downlink capacity") {
                let down = Self.parseMbps("Downlink capacity", in: self.output) ?? 0
                let up = Self.parseMbps("Uplink capacity", in: self.output) ?? 0
                if down > 0 {
                    let record = SpeedRecord(date: Date(), downMbps: down, upMbps: up)
                    SpeedTestStorage.save(record)
                    self.history = SpeedTestStorage.load()
                    notifyBody = "Downlink \(down) Mbps · Uplink \(up) Mbps"
                }
            }
            if self.output.isEmpty { notifyBody = "The speed test produced no result." }
            LongRunningTasks.shared.end(id: "network.speed", notifyTitle: "Speed test finished", notifyBody: notifyBody)
        }
    }

    private static func parseMbps(_ label: String, in text: String) -> Double? {
        guard let range = text.range(of: "\(label): ") else { return nil }
        let rest = text[range.upperBound...]
        let number = rest.prefix { $0.isNumber || $0 == "." }
        return Double(number)
    }
}

struct SpeedRecord: Codable, Identifiable, Equatable {
    let date: Date
    let downMbps: Double
    let upMbps: Double
    var id: Date { date }
}

enum SpeedTestStorage {
    static let key = "speedTestHistory"

    static func load() -> [SpeedRecord] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let records = try? JSONDecoder().decode([SpeedRecord].self, from: data) else { return [] }
        return records
    }

    static func save(_ record: SpeedRecord) {
        var records = load()
        records.insert(record, at: 0)
        if records.count > 10 { records.removeLast() }
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

struct SpeedTestView: View {
    @ObservedObject var module: SpeedTestModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(module.running ? "Running…" : "Start Test") { module.run() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(module.running)
                if !module.status.isEmpty {
                    Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            if !module.output.isEmpty {
                NativeScroll(height: 110) {
                    Text(module.output)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(height: 110)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            }
            if !module.history.isEmpty {
                Text("Recent results")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 4) {
                    ForEach(module.history.prefix(5)) { record in
                        HStack(spacing: 8) {
                            Text(DateFormatter.localizedString(from: record.date, dateStyle: .short, timeStyle: .short))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "↓ %.1f", record.downMbps))
                                .font(.system(size: 10.5, design: .monospaced))
                            Text(String(format: "↑ %.1f Mbps", record.upMbps))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Ping

@MainActor
final class PingModule: Module, ObservableObject {
    let id = "network.ping"
    let title = "Ping"
    let symbol = "wave.3.right"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }

    @Published var host: String = "apple.com"
    @Published var output: String = ""
    @Published var running = false

    var view: AnyView { AnyView(PingView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func ping() {
        guard !running else { return }
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        running = true
        output = ""
        ShellRunner.run("ping -c 3 -t 5 \(ShellRunner.quote(target)) 2>&1") { [weak self] out in
            guard let self else { return }
            self.running = false
            self.output = out
        }
    }
}

struct PingView: View {
    @ObservedObject var module: PingModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Host", text: $module.host)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .frame(maxWidth: 220)
                Button(module.running ? "Pinging…" : "Ping") { module.ping() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(module.running)
            }
            if !module.output.isEmpty {
                NativeScroll(height: 100) {
                    Text(module.output)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(height: 100)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            }
        }
    }
}
