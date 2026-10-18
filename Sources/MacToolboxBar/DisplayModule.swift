import AppKit
import CoreGraphics
import SwiftUI

struct DisplayReading: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let details: String
}
struct DisplayGamma {
    let red: [CGGammaValue]
    let green: [CGGammaValue]
    let blue: [CGGammaValue]
    static func read(_ id: CGDirectDisplayID) -> Self? {
        let capacity = CGDisplayGammaTableCapacity(id)
        guard capacity > 0, capacity <= 16384 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red; var blue = red; var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, capacity, &red, &green, &blue, &count) == .success, count > 0 else { return nil }
        return Self(red: Array(red.prefix(Int(count))), green: Array(green.prefix(Int(count))), blue: Array(blue.prefix(Int(count))))
    }
    static func boundedLevel(_ value: Double) -> Double { value.isFinite ? min(1, max(0.25, value)) : 1 }
    func apply(_ id: CGDirectDisplayID, level: Double) -> CGError {
        let factor = Float(Self.boundedLevel(level))
        var r = red.map { $0 * factor }; var g = green.map { $0 * factor }; var b = blue.map { $0 * factor }
        return CGSetDisplayTransferByTable(id, UInt32(r.count), &r, &g, &b)
    }
}

@MainActor
final class DisplayModule: Module, ObservableObject {
    let id = "system.displays"
    let title = "Displays & Dimming"
    let symbol = "display.2"
    let info = "Connected-display details and reversible software dimming. Hardware brightness, monitor contrast and DDC volume are not controlled."
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }
    @Published var displays: [DisplayReading] = []
    @Published var levels: [CGDirectDisplayID: Double] = [:]
    @Published var status = ""
    private var originals: [CGDirectDisplayID: DisplayGamma] = [:]
    private var observer: NSObjectProtocol?
    var view: AnyView { AnyView(DisplayToolView(module: self)) }
    func commands() -> [Command] { [Command(title: "Restore display dimming", keywords: ["brightness", "display", "restore"]) { [weak self] in self?.restore() }] }
    func start() {
        guard observer == nil else { return }
        refresh()
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.restore(); self?.refresh() }
        }
    }
    func stop() {
        restore()
        if let observer { NotificationCenter.default.removeObserver(observer) }; observer = nil
    }
    func refresh() {
        displays = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = number.uint32Value
            let mode = CGDisplayCopyDisplayMode(id)
            let refresh = mode.map { $0.refreshRate > 0 ? String(format: "%.1f Hz", $0.refreshRate) : "Refresh rate not reported / variable" } ?? "Mode unavailable"
            let pixels = mode.map { "\($0.pixelWidth) × \($0.pixelHeight) pixels" } ?? "Pixel dimensions unavailable"
            let details = "\(CGDisplayIsBuiltin(id) != 0 ? "Built-in" : "External / virtual") · ID \(id)\n\(pixels) · \(Int(screen.frame.width)) × \(Int(screen.frame.height)) points · \(String(format: "%.1f×", screen.backingScaleFactor)) scale\n\(refresh) · Rotation \(Int(CGDisplayRotation(id)))°\nMirrored: \(CGDisplayIsInMirrorSet(id) != 0 ? "Yes" : "No") · HDR headroom: \(String(format: "%.1f×", screen.maximumPotentialExtendedDynamicRangeColorComponentValue))"
            return DisplayReading(id: id, name: screen.localizedName, details: details)
        }
    }
    func apply(_ id: CGDirectDisplayID) {
        guard displays.contains(where: { $0.id == id }) else { return }
        if originals[id] == nil { originals[id] = DisplayGamma.read(id) }
        guard let original = originals[id] else { status = "This display does not expose a writable gamma table."; levels[id] = 1; return }
        let error = original.apply(id, level: levels[id] ?? 1)
        status = error == .success ? "Software dimming applied. Restore returns the captured color table." : "Display rejected software dimming (\(error.rawValue))."
        if error != .success { levels[id] = 1 }
    }
    func restore() {
        var failures: [String] = []
        for (id, original) in originals {
            if original.apply(id, level: 1) != .success { failures.append(String(id)) }
        }
        if failures.isEmpty { originals = [:]; levels = [:] }
        else {
            originals = originals.filter { failures.contains(String($0.key)) }
        }
        status = failures.isEmpty ? "Display dimming restored." : "Could not restore display(s): " + failures.joined(separator: ", ")
    }
}

struct DisplayToolView: View {
    @ObservedObject var module: DisplayModule
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlowLayout {
                Button("Refresh Displays") { module.refresh() }
                Button("Restore Dimming") { module.restore() }
                Button("Display Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") { NSWorkspace.shared.open(url) }
                }
            }.buttonStyle(.bordered).controlSize(.small)
            Text("Software dimming changes the color table; it does not lower the backlight or save display power. Other color tools, HDR and Night Shift may interfere. Dimming is restored when this tool is disabled or the app quits normally.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(module.displays) { display in
                VStack(alignment: .leading, spacing: 6) {
                    Text(display.name).font(.headline)
                    Text(display.details).font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Text("Software output: \(Int((module.levels[display.id] ?? 1) * 100))%")
                        .font(.caption).monospacedDigit()
                    Slider(value: Binding(get: { module.levels[display.id] ?? 1 }, set: { module.levels[display.id] = $0 }), in: 0.25...1,
                           onEditingChanged: { editing in if !editing { module.apply(display.id) } })
                        .accessibilityLabel("Software dimming for " + display.name)
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
            Text(module.displays.isEmpty ? "No connected displays reported." : module.status).font(.caption).foregroundStyle(.secondary)
        }
    }
}
