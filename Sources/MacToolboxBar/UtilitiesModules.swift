import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Vision

// MARK: Encoding tools

@MainActor
final class EncodingToolsModule: Module, ObservableObject {
    let id = "dev.encoding"
    let title = "Dev Encoding Tools"
    let symbol = "curlybraces"
    let defaultPresets: Set<Preset> = [.developer]
    var menuBarTitle: String { "" }

    @Published var input: String = ""
    @Published var base64: String = ""
    @Published var hashed: String = ""
    @Published var uuid: String = UUID().uuidString
    @Published var timestamp: String = ""
    @Published var regexPattern: String = ""
    @Published var regexResult: String = ""

    var view: AnyView { AnyView(EncodingToolsView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func encodeBase64() { base64 = Data(input.utf8).base64EncodedString() }
    func decodeBase64() {
        if let data = Data(base64Encoded: input), let s = String(data: data, encoding: .utf8) { base64 = s }
        else { base64 = "Invalid Base64" }
    }
    func hash() {
        let data = Data(input.utf8)
        let sha = SHA256.hash(data: data)
        hashed = sha.map { String(format: "%02x", $0) }.joined()
    }
    func newUUID() { uuid = UUID().uuidString }
    func nowTimestamp() { timestamp = String(Int(Date().timeIntervalSince1970)) }
    func testRegex() {
        do {
            let regex = try NSRegularExpression(pattern: regexPattern)
            let range = NSRange(input.startIndex..., in: input)
            let matches = regex.matches(in: input, range: range)
            regexResult = "Matches: \(matches.count)"
        } catch {
            regexResult = "Invalid regex"
        }
    }
}

struct EncodingToolsView: View {
    @ObservedObject var module: EncodingToolsModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Input", text: $module.input).textFieldStyle(.roundedBorder)
            VStack(spacing: 7) {
                Button("Base64 Encode") { module.encodeBase64() }
                    .frame(maxWidth: .infinity)
                Button("Base64 Decode") { module.decodeBase64() }
                    .frame(maxWidth: .infinity)
                Button("SHA-256 hash") { module.hash() }
                    .frame(maxWidth: .infinity)
                Button("New UUID") { module.newUUID() }
                    .frame(maxWidth: .infinity)
                Button("Current timestamp") { module.nowTimestamp() }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if !module.base64.isEmpty { Text("Base64: \(module.base64)").font(.caption).textSelection(.enabled) }
            if !module.hashed.isEmpty { Text("SHA-256: \(module.hashed)").font(.caption).textSelection(.enabled) }
            if !module.uuid.isEmpty { Text("UUID: \(module.uuid)").font(.caption).textSelection(.enabled) }
            if !module.timestamp.isEmpty { Text("Timestamp: \(module.timestamp)").font(.caption) }
            HStack {
                TextField("Regex", text: $module.regexPattern).textFieldStyle(.roundedBorder)
                Button("Test") { module.testRegex() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if !module.regexResult.isEmpty { Text(module.regexResult).font(.caption) }
        }
    }
}

// MARK: Screenshot OCR

@MainActor
final class ScreenshotOCRModule: Module, ObservableObject {
    let id = "screenshot.ocr"
    let title = "Screenshot + OCR"
    let symbol = "text.viewfinder"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var ocrText: String = ""
    @Published var status: String = ""

    var view: AnyView { AnyView(ScreenshotOCRView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func capture() {
        let path = NSTemporaryDirectory() + "shot.png"
        status = "Select an area… (Esc to cancel)"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.launchPath = "/usr/sbin/screencapture"
            p.arguments = ["-i", path]
            do { try p.run(); p.waitUntilExit() } catch {
                DispatchQueue.main.async { self?.status = "Capture failed: \(error.localizedDescription)" }
                return
            }
            guard FileManager.default.fileExists(atPath: path) else {
                DispatchQueue.main.async { self?.status = "No image captured." }
                return
            }
            DispatchQueue.main.async {
                self?.status = "Running OCR…"
                self?.ocr(path: path)
            }
        }
    }

    private func ocr(path: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let image = NSImage(contentsOfFile: path),
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                DispatchQueue.main.async { self?.status = "Could not read image." }
                return
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            do { try handler.perform([request]) } catch {
                DispatchQueue.main.async { self?.status = "OCR failed: \(error.localizedDescription)" }
                return
            }
            let text = request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
            DispatchQueue.main.async {
                self?.ocrText = text
                self?.status = text.isEmpty ? "No text found in the captured area." : "Done"
            }
        }
    }
}

struct ScreenshotOCRView: View {
    @ObservedObject var module: ScreenshotOCRModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Capture Selection") { module.capture() }.buttonStyle(.bordered)
            if !module.status.isEmpty { Text(module.status).font(.caption).foregroundStyle(.secondary) }
            NativeScroll(height: 100) {
                Text(module.ocrText.isEmpty ? "OCR text appears here." : module.ocrText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(8)
            }
            .frame(height: 100)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
        }
    }
}

// MARK: Dev cache cleaner

@MainActor
final class DevCacheModule: Module, ObservableObject {
    let id = "dev.cache"
    let title = "Dev Cache Cleaner"
    let symbol = "externaldrive.badge.xmark"
    let defaultPresets: Set<Preset> = [.developer]
    var menuBarTitle: String { "" }

    @Published var sizes: [String: String] = [:]
    @Published var status: String = ""

    let targets: [(String, String)] = [
        ("Xcode DerivedData", "\(NSHomeDirectory())/Library/Developer/Xcode/DerivedData"),
        ("npm cache", "\(NSHomeDirectory())/.npm"),
        ("pip cache", "\(NSHomeDirectory())/Library/Caches/pip"),
        ("Homebrew cache", "\(NSHomeDirectory())/Library/Caches/Homebrew")
    ]

    var view: AnyView { AnyView(DevCacheView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { measure() }
    func stop() {}

    func measure() {
        status = "Measuring…"
        let targets = self.targets
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var dict: [String: String] = [:]
            for (name, path) in targets {
                dict[name] = Self.sizeOf(path: path)
            }
            DispatchQueue.main.async {
                self?.sizes = dict
                self?.status = ""
            }
        }
    }

    func clean(path: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var result = ""
            do {
                if FileManager.default.fileExists(atPath: path) {
                    try FileManager.default.removeItem(atPath: path)
                    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                    result = "Cleaned: \(path)"
                } else {
                    result = "Not found: \(path)"
                }
            } catch {
                result = "Error: \(error.localizedDescription)"
            }
            DispatchQueue.main.async {
                self?.status = result
                self?.measure()
            }
        }
    }

    private nonisolated static func sizeOf(path: String) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "missing" }
        var total: Int64 = 0
        let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
        while let url = enumerator?.nextObject() as? URL {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: total)
    }
}

struct DevCacheView: View {
    @ObservedObject var module: DevCacheModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Spacer(); Button("Measure") { module.measure() }.buttonStyle(.bordered).controlSize(.small) }
            ForEach(module.targets, id: \.0) { name, path in
                HStack {
                    VStack(alignment: .leading) {
                        Text(name)
                        Text(module.sizes[name] ?? "...").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Clean") { module.clean(path: path) }.buttonStyle(.borderless)
                }
            }
            if !module.status.isEmpty { Text(module.status).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
