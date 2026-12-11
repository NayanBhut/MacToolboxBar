import AppKit
import SwiftUI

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
    /// Preview artwork per style. `preview(_:)` is called from view bodies
    /// (header logo on every PanelView render), and each uncached call
    /// allocates a fresh 1024×1024 NSImage whose drawing handler SwiftUI
    /// then re-rasterizes at display size — pure main-thread cost per click.
    private var previewCache: [ToolboxIconStyle: NSImage] = [:]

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
        if let cached = previewCache[style] { return cached }
        let image = style == .original ? (originalImage ?? ToolboxIconArtwork.image(.original)) : ToolboxIconArtwork.image(style)
        previewCache[style] = image
        return image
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
