import AppKit
import SwiftUI

enum ToolboxIconStyle: String, CaseIterable, Identifiable {
    case original = "Original"
    case clock = "Clock"
    case binaryClock = "Binary Clock"
    var id: String { rawValue }
}

/// Code-drawn artwork; no dependency on the old clock's views, assets or timers.
enum ToolboxIconArtwork {
    static let previewDate = Date(timeIntervalSince1970: 37_476) // 10:24:36 UTC
    static func image(_ style: ToolboxIconStyle, date: Date = previewDate, calendar: Calendar? = nil) -> NSImage {
        var zone = calendar ?? Calendar(identifier: .gregorian)
        if calendar == nil { zone.timeZone = TimeZone(secondsFromGMT: 0)! }
        let reading = BinaryClockReading(date: date, use24Hour: true, calendar: zone)
        return NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in
            let tile = NSBezierPath(roundedRect: NSRect(x: 60, y: 60, width: 904, height: 904), xRadius: 205, yRadius: 205)
            NSGradient(starting: NSColor(srgbRed: 0.18, green: 0.39, blue: 0.96, alpha: 1), ending: NSColor(srgbRed: 0.53, green: 0.23, blue: 0.91, alpha: 1))?.draw(in: tile, angle: -45)
            if style == .binaryClock {
                for (column, digit) in reading.digits.enumerated() {
                    for (row, weight) in BinaryClockReading.weights.enumerated() {
                        let cell = NSBezierPath(roundedRect: NSRect(x: 194 + column * 100 + (column / 2) * 20, y: 652 - row * 116, width: 76, height: 76), xRadius: 17, yRadius: 17)
                        NSColor.white.withAlphaComponent(BinaryClockReading.isLit(digit, weight: weight) ? 1 : 0.16).setFill()
                        cell.fill()
                        NSColor.white.withAlphaComponent(0.45).setStroke(); cell.lineWidth = 3; cell.stroke()
                    }
                }
                for (index, title) in ["H", "M", "S"].enumerated() {
                    drawText(title, at: NSPoint(x: 250 + index * 220, y: 782), size: 65)
                }
                let label = String(format: "%02d:%02d:%02d", reading.hour, reading.minute, reading.second)
                drawText(label, at: NSPoint(x: 238, y: 155), size: 108)
            } else {
                NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 198, y: 198, width: 628, height: 628)).fill()
                NSColor(srgbRed: 0.18, green: 0.23, blue: 0.48, alpha: 1).setStroke()
                for index in 0..<12 {
                    let angle = Double(index) * .pi / 6
                    let tick = NSBezierPath(); tick.lineWidth = 10
                    tick.move(to: point(angle: angle, radius: 260)); tick.line(to: point(angle: angle, radius: 280)); tick.stroke()
                }
                hand(angle: .pi / 2 - (Double(reading.hour % 12) + Double(reading.minute) / 60) * .pi / 6, length: 145, width: 30)
                hand(angle: .pi / 2 - Double(reading.minute) * .pi / 30, length: 223, width: 22)
                NSColor(srgbRed: 0.56, green: 0.28, blue: 0.93, alpha: 1).setFill()
                NSBezierPath(ovalIn: NSRect(x: 487, y: 487, width: 50, height: 50)).fill()
            }
            return true
        }
    }
    private static func point(angle: Double, radius: Double) -> NSPoint {
        NSPoint(x: 512 + cos(angle) * radius, y: 512 + sin(angle) * radius)
    }
    private static func hand(angle: Double, length: Double, width: CGFloat) {
        let path = NSBezierPath(); path.lineWidth = width; path.lineCapStyle = .round
        path.move(to: NSPoint(x: 512, y: 512)); path.line(to: point(angle: angle, radius: length)); path.stroke()
    }
    private static func drawText(_ text: String, at point: NSPoint, size: CGFloat) {
        (text as NSString).draw(at: point, withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor.white])
    }
}

@MainActor
final class AppIconOptions: ObservableObject {
    static let shared = AppIconOptions()
    @Published private(set) var style: ToolboxIconStyle
    @Published private(set) var status = "Choose an icon, then apply it to this app."
    @Published var showInDock: Bool {
        didSet {
            guard showInDock != oldValue else { return }
            defaults.set(showInDock, forKey: "showAppInDock")
            setDockVisibility(showInDock)
            refreshDock(at: Date(), force: true)
        }
    }
    let originalImage: NSImage?
    private let defaults: UserDefaults
    private let appURL: URL
    private let writeFinderIcon: (NSImage?, URL) -> Bool
    private let writeDockIcon: (NSImage?) -> Void
    private let setDockVisibility: (Bool) -> Void
    private var lastDockKey: String?

    init(defaults: UserDefaults = .standard, bundle: Bundle = .main,
         writeFinderIcon: @escaping (NSImage?, URL) -> Bool = { NSWorkspace.shared.setIcon($0, forFile: $1.path, options: []) },
         writeDockIcon: @escaping (NSImage?) -> Void = { NSApp.applicationIconImage = $0 },
         setDockVisibility: @escaping (Bool) -> Void = { NSApp.setActivationPolicy($0 ? .regular : .accessory) }) {
        self.defaults = defaults; appURL = bundle.bundleURL
        self.writeFinderIcon = writeFinderIcon; self.writeDockIcon = writeDockIcon; self.setDockVisibility = setDockVisibility
        style = ToolboxIconStyle(rawValue: defaults.string(forKey: "toolboxAppIcon") ?? "") ?? .original
        showInDock = defaults.bool(forKey: "showAppInDock")
        originalImage = bundle.path(forResource: "AppIcon", ofType: "icns").flatMap(NSImage.init(contentsOfFile:))
    }
    func start() {
        setDockVisibility(showInDock)
        refreshDock(at: Date(), force: true)
    }
    func preview(_ style: ToolboxIconStyle) -> NSImage? {
        style == .original ? originalImage : ToolboxIconArtwork.image(style)
    }
    /// Finder custom icons are written only on Apply, never once per second.
    func apply(_ choice: ToolboxIconStyle) {
        guard appURL.pathExtension.lowercased() == "app" else {
            status = "Run the packaged Mac Toolbox app to change its Finder icon."; return
        }
        guard writeFinderIcon(choice == .original ? nil : preview(choice), appURL) else {
            status = "macOS could not update this app’s Finder icon. The previous icon is still selected."; return
        }
        style = choice
        defaults.set(choice.rawValue, forKey: "toolboxAppIcon")
        refreshDock(at: Date(), force: true)
        switch choice {
        case .original: status = "Original app icon restored."
        case .clock: status = "Clock icon applied to Finder and Dock."
        case .binaryClock: status = "Binary Clock icon applied. Finder uses the fixed preview; enable Show app in Dock for live time."
        }
    }
    func refreshDock(at date: Date, force: Bool = false) {
        let second = Int64(date.timeIntervalSince1970.rounded(.down))
        let key = style.rawValue + (style == .binaryClock && showInDock ? "\(second)" : "")
        guard force || key != lastDockKey else { return }
        lastDockKey = key
        if style == .original { writeDockIcon(originalImage) }
        else {
            let image = style == .binaryClock && showInDock
                ? ToolboxIconArtwork.image(style, date: date, calendar: .autoupdatingCurrent)
                : ToolboxIconArtwork.image(style)
            writeDockIcon(image)
        }
    }
}

struct AppIconOptionsView: View {
    @ObservedObject var options: AppIconOptions = .shared
    @State private var selection: ToolboxIconStyle = .original
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("App icon — Dock & Finder").font(.system(size: 12, weight: .semibold))
            HStack(alignment: .center, spacing: 12) {
                if let image = options.preview(selection) {
                    Image(nsImage: image).resizable().interpolation(.high).frame(width: 64, height: 64)
                        .accessibilityLabel("\(selection.rawValue) app icon preview")
                }
                Picker("Icon", selection: $selection) {
                    ForEach(ToolboxIconStyle.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
            }
            FlowLayout {
                Button("Apply App Icon") { options.apply(selection) }
                Button("Restore Original Icon") { options.apply(.original); selection = options.style }
            }.buttonStyle(.bordered)
            Toggle("Show app in Dock", isOn: $options.showInDock)
            Text("Binary Clock shows live 24-hour time in the Dock. Finder uses the fixed icon preview. This changes this app’s icon, separately from the menu bar display.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(options.status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { selection = options.style }
    }
}
