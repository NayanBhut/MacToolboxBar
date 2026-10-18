import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Scratchpad (auto-saving notes)

@MainActor
final class ScratchpadModule: Module, ObservableObject {
    let id = "tools.scratchpad"
    let title = "Scratchpad"
    let symbol = "note.text"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    static let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacToolboxBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("scratchpad.txt")
    }()

    @Published var text: String { didSet { scheduleSave() } }
    @Published var savedNote: String = "Saved"

    private var saveWorkItem: DispatchWorkItem?

    init() {
        text = (try? String(contentsOf: Self.fileURL, encoding: .utf8)) ?? ""
    }

    var view: AnyView { AnyView(ScratchpadView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let value = text
        let item = DispatchWorkItem { [weak self] in
            try? value.write(to: Self.fileURL, atomically: true, encoding: .utf8)
            DispatchQueue.main.async {
                self?.savedNote = "Saved " + DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
            }
        }
        saveWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    func clear() {
        let alert = NSAlert()
        alert.messageText = "Clear the scratchpad?"
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            text = ""
        }
    }
}

struct ScratchpadView: View {
    @ObservedObject var module: ScratchpadModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $module.text)
                .font(.system(size: 12))
                .frame(height: 130)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
            HStack {
                Text("\(module.text.count) chars")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Text(module.savedNote)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear…") { module.clear() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - Password generator

@MainActor
final class PasswordGeneratorModule: Module, ObservableObject {
    let id = "tools.password"
    let title = "Password Generator"
    let symbol = "key"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var length: Double = 20
    @Published var useUpper = true
    @Published var useLower = true
    @Published var useDigits = true
    @Published var useSymbols = false
    @Published var password = ""
    @Published var status = ""

    var view: AnyView { AnyView(PasswordGeneratorView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func generate() {
        var charset = ""
        if useLower { charset += "abcdefghijklmnopqrstuvwxyz" }
        if useUpper { charset += "ABCDEFGHIJKLMNOPQRSTUVWXYZ" }
        if useDigits { charset += "0123456789" }
        if useSymbols { charset += "!@#$%^&*-_=+?" }
        guard !charset.isEmpty else {
            status = "Pick at least one character set."
            return
        }
        var rng = SystemRandomNumberGenerator()
        password = String((0..<Int(length)).map { _ in
            charset[charset.index(charset.startIndex, offsetBy: Int.random(in: 0..<charset.count, using: &rng))]
        })
        status = ""
    }

    func copy(to pb: NSPasteboard = .general) {
        guard !password.isEmpty else { return }
        pb.clearContents()
        pb.setString(password, forType: .string)
        pb.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        status = "Copied with a confidential marker for clipboard managers."
    }
}

struct PasswordGeneratorView: View {
    @ObservedObject var module: PasswordGeneratorModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Slider(value: $module.length, in: 8...64, step: 1)
                Text("\(Int(module.length)) chars")
                    .font(.system(size: 10.5, design: .monospaced))
                    .fixedSize()
            }
            FlowLayout(spacing: 12) {
                Toggle("A-Z", isOn: $module.useUpper).font(.system(size: 10.5))
                Toggle("a-z", isOn: $module.useLower).font(.system(size: 10.5))
                Toggle("0-9", isOn: $module.useDigits).font(.system(size: 10.5))
                Toggle("!@#", isOn: $module.useSymbols).font(.system(size: 10.5))
            }
            .toggleStyle(.checkbox)

            HStack(spacing: 8) {
                Button("Generate") { module.generate() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Copy") { module.copy() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(module.password.isEmpty)
            }

            if !module.password.isEmpty {
                Text(module.password)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            }
            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Unit converter

struct UnitDef {
    let name: String
    let factor: Double
}

@MainActor
final class UnitConverterModule: Module, ObservableObject {
    let id = "tools.units"
    let title = "Unit Converter"
    let symbol = "arrow.left.arrow.right"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    static let temperatureNames = ["°C", "°F", "K"]
    static let temperatureIndex = 2

    static let categories: [(name: String, units: [UnitDef])] = [
        ("Length", [UnitDef(name: "m", factor: 1), UnitDef(name: "km", factor: 1000), UnitDef(name: "cm", factor: 0.01), UnitDef(name: "mm", factor: 0.001), UnitDef(name: "mi", factor: 1609.344), UnitDef(name: "yd", factor: 0.9144), UnitDef(name: "ft", factor: 0.3048), UnitDef(name: "in", factor: 0.0254)]),
        ("Weight", [UnitDef(name: "kg", factor: 1), UnitDef(name: "g", factor: 0.001), UnitDef(name: "lb", factor: 0.45359237), UnitDef(name: "oz", factor: 0.0283495231)]),
        ("Temp", []),
        ("Data", [UnitDef(name: "B", factor: 1), UnitDef(name: "KB", factor: 1024), UnitDef(name: "MB", factor: 1048576), UnitDef(name: "GB", factor: 1073741824), UnitDef(name: "TB", factor: 1099511627776)]),
        ("Speed", [UnitDef(name: "km/h", factor: 1), UnitDef(name: "mph", factor: 1.609344), UnitDef(name: "m/s", factor: 3.6), UnitDef(name: "kn", factor: 1.852)])
    ]

    @Published var categoryIndex = 0
    @Published var input: String = "1"
    @Published var fromIndex = 0
    @Published var toIndex = 1

    var view: AnyView { AnyView(UnitConverterView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    var unitNames: [String] {
        categoryIndex == Self.temperatureIndex
            ? Self.temperatureNames
            : Self.categories[categoryIndex].units.map { $0.name }
    }

    func setCategory(_ index: Int) {
        categoryIndex = index
        fromIndex = 0
        toIndex = min(1, max(0, unitNames.count - 1))
    }

    func swap() {
        let f = fromIndex
        fromIndex = toIndex
        toIndex = f
    }

    var result: String {
        guard let value = Double(input.replacingOccurrences(of: ",", with: ".")) else { return "—" }
        let names = unitNames
        guard names.indices.contains(fromIndex), names.indices.contains(toIndex) else { return "—" }
        if categoryIndex == Self.temperatureIndex {
            let celsius: Double
            switch fromIndex {
            case 0: celsius = value
            case 1: celsius = (value - 32) / 1.8
            default: celsius = value - 273.15
            }
            let out: Double
            switch toIndex {
            case 0: out = celsius
            case 1: out = celsius * 1.8 + 32
            default: out = celsius + 273.15
            }
            return String(format: "%.2f %@", out, names[toIndex])
        }
        let units = Self.categories[categoryIndex].units
        let out = value * units[fromIndex].factor / units[toIndex].factor
        return String(format: "%@ %@", out >= 100 ? String(format: "%.1f", out) : String(format: "%.4g", out), units[toIndex].name)
    }
}

struct UnitConverterView: View {
    @ObservedObject var module: UnitConverterModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Category", selection: Binding(
                get: { module.categoryIndex },
                set: { module.setCategory($0) }
            )) {
                ForEach(Array(UnitConverterModule.categories.enumerated()), id: \.offset) { index, cat in
                    Text(cat.name).tag(index)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 8) {
                TextField("Value", text: $module.input)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 90)
                Picker("", selection: $module.fromIndex) {
                    ForEach(Array(module.unitNames.enumerated()), id: \.offset) { i, name in
                        Text(name).tag(i)
                    }
                }
                .labelsHidden()
                .frame(width: 84)
                Button {
                    module.swap()
                } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 10))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Swap units")
                Picker("", selection: $module.toIndex) {
                    ForEach(Array(module.unitNames.enumerated()), id: \.offset) { i, name in
                        Text(name).tag(i)
                    }
                }
                .labelsHidden()
                .frame(width: 84)
            }

            HStack(spacing: 8) {
                Text("=")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(module.result)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .textSelection(.enabled)
            }
        }
    }
}

// MARK: - World clocks

@MainActor
final class TimezonesModule: Module, ObservableObject {
    let id = "timezones"
    let title = "World Clocks"
    let symbol = "globe"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var zones: [String] { didSet { UserDefaults.standard.set(zones, forKey: "worldClockZones") } }
    @Published var newZone: String = ""
    @Published var status: String = ""

    init() {
        if let saved = UserDefaults.standard.stringArray(forKey: "worldClockZones"), !saved.isEmpty {
            zones = saved
        } else {
            zones = [TimeZone.current.identifier, "America/New_York", "Europe/London", "Asia/Dubai", "Asia/Kolkata", "Asia/Tokyo"]
        }
    }

    var view: AnyView { AnyView(TimezonesView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func add() {
        let id = newZone.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { return }
        guard zones.firstIndex(of: id) == nil else {
            status = "Already in the list."
            return
        }
        guard TimeZone(identifier: id) != nil else {
            status = "Unknown id — try something like Asia/Tokyo."
            return
        }
        zones.append(id)
        newZone = ""
        status = ""
    }

    func remove(_ id: String) {
        zones.removeAll { $0 == id }
    }

    func city(_ zoneID: String) -> String {
        zoneID.split(separator: "/").last?.replacingOccurrences(of: "_", with: " ") ?? zoneID
    }

    private var formatters: [String: DateFormatter] = [:]

    func timeString(for zoneID: String) -> String {
        guard TimeZone(identifier: zoneID) != nil else { return "—" }
        let formatter: DateFormatter
        if let cached = formatters[zoneID] {
            formatter = cached
        } else {
            let f = DateFormatter()
            f.timeZone = TimeZone(identifier: zoneID)
            f.dateFormat = "EEE HH:mm"
            formatters[zoneID] = f
            formatter = f
        }
        return formatter.string(from: Date())
    }
}

struct TimezonesView: View {
    @ObservedObject var module: TimezonesModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                VStack(spacing: 6) {
                    ForEach(module.zones, id: \.self) { zone in
                        HStack(spacing: 10) {
                            Text(module.city(zone))
                                .font(.system(size: 12, weight: .medium))
                            Spacer(minLength: 8)
                            Text(module.timeString(for: zone))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Button {
                                module.remove(zone)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove \(module.city(zone))")
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                    }
                }
            }

            HStack(spacing: 6) {
                TextField("Add timezone (Asia/Tokyo)…", text: $module.newZone)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit { module.add() }
                Button("Add") { module.add() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Text snippets

@MainActor
final class SnippetsModule: Module, ObservableObject {
    let id = "tools.snippets"
    let title = "Snippets"
    let symbol = "doc.plaintext"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var snippets: [String] { didSet { persist() } }
    @Published var newSnippet: String = ""
    @Published var status: String = ""

    init() {
        snippets = UserDefaults.standard.stringArray(forKey: "textSnippets") ?? []
    }

    var view: AnyView { AnyView(SnippetsView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    private func persist() {
        UserDefaults.standard.set(snippets, forKey: "textSnippets")
    }

    func add(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !snippets.contains(trimmed) else {
            status = "Already saved."
            return
        }
        snippets.insert(trimmed, at: 0)
        if snippets.count > 50 { snippets.removeLast() }
        status = ""
    }

    func addFromClipboard() {
        if let s = NSPasteboard.general.string(forType: .string), !s.isEmpty {
            add(s)
        } else {
            status = "Clipboard has no text."
        }
    }

    func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        status = "Copied."
    }

    func remove(_ text: String) {
        snippets.removeAll { $0 == text }
    }
}

struct SnippetsView: View {
    @ObservedObject var module: SnippetsModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("New snippet…", text: $module.newSnippet)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit {
                        module.add(module.newSnippet)
                        module.newSnippet = ""
                    }
                Button("Clipboard") { module.addFromClipboard() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Save") {
                    module.add(module.newSnippet)
                    module.newSnippet = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if module.snippets.isEmpty {
                Text("No snippets yet — save email addresses, replies, code blocks…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                NativeScroll(height: 120) {
                    VStack(spacing: 6) {
                        ForEach(Array(module.snippets.enumerated()), id: \.offset) { _, snippet in
                            HStack(spacing: 6) {
                                Text(snippet.replacingOccurrences(of: "\n", with: " "))
                                    .font(.system(size: 11.5))
                                    .lineLimit(1)
                                Spacer()
                                Button("Copy") { module.copy(snippet) }
                                    .buttonStyle(.borderless)
                                    .controlSize(.small)
                                Button {
                                    module.remove(snippet)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.borderless)
                                .help("Delete snippet")
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                        }
                    }
                    .padding(8)
                }
                .frame(height: 120)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            }
            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Clipboard files & images

struct PasteboardFile: Identifiable {
    let id = UUID()
    let name: String
    let path: String
}

@MainActor
final class ClipboardInspectorModule: Module, ObservableObject {
    let id = "clipboard.files"
    let title = "Clipboard Contents"
    let symbol = "clipboard"
    let defaultPresets: Set<Preset> = [.general, .power, .developer]
    var menuBarTitle: String { "" }

    @Published var files: [PasteboardFile] = []
    @Published var image: NSImage?
    @Published var summary: String = ""
    @Published var status: String = ""

    var view: AnyView { AnyView(ClipboardInspectorView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func inspect() {
        let pb = NSPasteboard.general
        let urls = ((pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]) ?? []).filter { $0.isFileURL }
        files = urls.map { PasteboardFile(name: $0.lastPathComponent, path: $0.path) }
        image = NSImage(pasteboard: pb)

        if !files.isEmpty {
            summary = "\(files.count) file(s)"
        } else if image != nil {
            summary = "Image"
        } else if pb.string(forType: .string) != nil {
            summary = "Text (see Clipboard History)"
        } else if pb.changeCount == 0 {
            summary = "Empty"
        } else {
            summary = "Something non-standard"
        }
        status = ""
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func saveImageToDesktop() {
        guard let image else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let url = URL(fileURLWithPath: NSHomeDirectory() + "/Desktop/Clipboard-\(f.string(from: Date())).png")
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            status = "Could not convert image."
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

struct ClipboardInspectorView: View {
    @ObservedObject var module: ClipboardInspectorModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(module.summary.isEmpty ? "—" : module.summary)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Button("Refresh") { module.inspect() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))

            if !module.files.isEmpty {
                VStack(spacing: 6) {
                    ForEach(module.files) { file in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                                .resizable()
                                .frame(width: 20, height: 20)
                            Text(file.name)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Button("Reveal") { module.reveal(file.path) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.045)))
                    }
                }
            }

            if let image = module.image {
                HStack(spacing: 12) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 110, maxHeight: 80)
                        .background(Color.white.opacity(0.9))
                        .cornerRadius(6)
                    Button("Save PNG to Desktop") { module.saveImageToDesktop() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Spacer()
                }
            }

            if !module.status.isEmpty {
                Text(module.status).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}
