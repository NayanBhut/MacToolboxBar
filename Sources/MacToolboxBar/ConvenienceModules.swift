import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Keep awake scheduler

@MainActor
final class KeepAwakeModule: Module, ObservableObject {
    let id = "system.awake"
    let title = "Keep Awake"
    let symbol = "moon.zzz"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var status: String = "Off"
    @Published private(set) var isAwake: Bool = false
    private var process: Process?

    var isActive: Bool { process != nil }

    var view: AnyView { AnyView(KeepAwakeView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() { stopAwake() }

    func startFor(minutes: Int) {
        stopAwake()
        let p = Process()
        p.launchPath = "/usr/bin/caffeinate"
        p.arguments = ["-d", "-t", "\(minutes * 60)"]
        do { try p.run() } catch {
            status = "Failed: \(error.localizedDescription)"
            return
        }
        process = p
        isAwake = true
        attachTerminationHandler(to: p)
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
        status = "Awake until \(f.string(from: end))"
    }

    func startIndefinitely() {
        stopAwake()
        let p = Process()
        p.launchPath = "/usr/bin/caffeinate"
        p.arguments = ["-d"]
        do { try p.run() } catch {
            status = "Failed: \(error.localizedDescription)"
            return
        }
        process = p
        isAwake = true
        attachTerminationHandler(to: p)
        status = "Awake indefinitely"
    }

    func stopAwake() {
        process?.terminate()
        process = nil
        isAwake = false
        status = "Off"
    }

    private func attachTerminationHandler(to process: Process) {
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.process?.isRunning == false else { return }
                self.process = nil
                self.isAwake = false
                self.status = "Off"
            }
        }
    }
}

struct KeepAwakeView: View {
    @ObservedObject var module: KeepAwakeModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 7) {
                Button("Keep Awake — 15 min") { module.startFor(minutes: 15) }
                    .frame(maxWidth: .infinity)
                Button("Keep Awake — 1 hour") { module.startFor(minutes: 60) }
                    .frame(maxWidth: .infinity)
                Button("Keep Awake — until I stop it") { module.startIndefinitely() }
                    .frame(maxWidth: .infinity)
                Button("Stop Keeping Awake") { module.stopAwake() }
                    .frame(maxWidth: .infinity)
                    .disabled(!module.isAwake)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Screenshot actions

@MainActor
final class ScreenshotModule: Module, ObservableObject {
    let id = "utils.screenshot"
    let title = "Screenshots"
    let symbol = "camera.viewfinder"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var status: String = "Pick a capture mode."

    var view: AnyView { AnyView(ScreenshotView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func regionToClipboard() {
        capture(args: ["-i", "-c"], note: "Region copied to clipboard.")
    }

    func fullToClipboard() {
        capture(args: ["-c"], note: "Screen copied to clipboard.")
    }

    func windowToClipboard() {
        capture(args: ["-w", "-c"], note: "Window copied to clipboard.")
    }

    func regionToDesktop() {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let path = NSHomeDirectory() + "/Desktop/MacToolbox-\(f.string(from: Date())).png"
        capture(args: ["-i", path], note: "Saved to Desktop.")
    }

    private func capture(args: [String], note: String) {
        status = "Capturing…"
        let proc = Process()
        proc.launchPath = "/usr/sbin/screencapture"
        proc.arguments = args
        let procRef = proc
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do { try procRef.run(); procRef.waitUntilExit() } catch {
                DispatchQueue.main.async { self?.status = "Failed: \(error.localizedDescription)" }
                return
            }
            DispatchQueue.main.async {
                self?.status = procRef.terminationStatus == 0 ? note : "Capture cancelled."
            }
        }
    }
}

struct ScreenshotView: View {
    @ObservedObject var module: ScreenshotModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 7) {
                Button("Capture region → clipboard") { module.regionToClipboard() }
                    .frame(maxWidth: .infinity)
                Button("Capture window → clipboard") { module.windowToClipboard() }
                    .frame(maxWidth: .infinity)
                Button("Capture full screen → clipboard") { module.fullToClipboard() }
                    .frame(maxWidth: .infinity)
                Button("Capture region → Desktop file") { module.regionToDesktop() }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Color picker

@MainActor
final class ColorPickerModule: Module, ObservableObject {
    let id = "utils.colorpicker"
    let title = "Color Picker"
    let symbol = "eyedropper"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var hex: String = ""
    @Published var rgb: String = ""
    @Published var status: String = "Click Pick, then click any pixel on screen."

    var view: AnyView { AnyView(ColorPickerView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func pick() {
        status = "Click anywhere on screen…"
        NSColorSampler().show { [weak self] color in
            guard let self else { return }
            DispatchQueue.main.async {
                guard let color, let c = color.usingColorSpace(.sRGB) else {
                    self.status = "No color picked."
                    return
                }
                let r = Int(round(c.redComponent * 255))
                let g = Int(round(c.greenComponent * 255))
                let b = Int(round(c.blueComponent * 255))
                self.hex = String(format: "#%02X%02X%02X", r, g, b)
                self.rgb = "rgb(\(r), \(g), \(b))"
                self.status = ""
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

struct ColorPickerView: View {
    @ObservedObject var module: ColorPickerModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(color(fromHex: module.hex) ?? Color.primary.opacity(0.08))
                    .frame(width: 40, height: 28)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.12)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(module.hex.isEmpty ? "—" : module.hex)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                    if !module.rgb.isEmpty {
                        Text(module.rgb).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Pick") { module.pick() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                if !module.hex.isEmpty {
                    Button("Copy HEX") { module.copy(module.hex) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
            Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }

    private func color(fromHex hex: String) -> Color? {
        guard hex.hasPrefix("#"), hex.count == 7 else { return nil }
        var value: UInt64 = 0
        guard Scanner(string: String(hex.dropFirst())).scanHexInt64(&value) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

// MARK: - QR code

@MainActor
final class QRCodeModule: Module, ObservableObject {
    let id = "utils.qr"
    let title = "QR Code"
    let symbol = "qrcode"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var input: String = ""
    @Published var image: NSImage?
    @Published var status: String = "Type text or pull it from the clipboard."

    var view: AnyView { AnyView(QRCodeView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func fromClipboard() {
        if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
            input = text
            generate()
        } else {
            status = "Clipboard has no text."
        }
    }

    func generate() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            status = "Nothing to encode."
            return
        }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else {
            status = "Could not build QR code."
            return
        }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else {
            status = "Could not render QR code."
            return
        }
        image = NSImage(cgImage: cg, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
        status = ""
    }

    func save() {
        guard let image else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.png]
        panel.nameFieldStringValue = "QRCode.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            status = "Export failed."
            return
        }
        do {
            try png.write(to: url)
            status = "Saved to \(url.lastPathComponent)"
        } catch {
            status = "Save failed: \(error.localizedDescription)"
        }
    }
}

struct QRCodeView: View {
    @ObservedObject var module: QRCodeModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("Text to encode", text: $module.input)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .frame(maxWidth: .infinity)
            }
            VStack(spacing: 7) {
                Button("Use clipboard text") { module.fromClipboard() }
                    .frame(maxWidth: .infinity)
                Button("Generate QR code") { module.generate() }
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.borderedProminent)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if let image = module.image {
                VStack(alignment: .center, spacing: 8) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 130, height: 130)
                        .background(Color.white)
                        .cornerRadius(6)
                    Button("Save PNG…") { module.save() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                    if !module.status.isEmpty {
                        Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
            } else if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}
