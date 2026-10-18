import AppKit
import Foundation
import Testing
@testable import MacToolboxBar

@Test @MainActor func appIconArtworkRendersAndBinaryTimeChanges() throws {
    let binary = ToolboxIconArtwork.image(.binaryClock)
    let next = ToolboxIconArtwork.image(.binaryClock, date: ToolboxIconArtwork.previewDate.addingTimeInterval(1))
    let analog = ToolboxIconArtwork.image(.clock)
    let firstData = try #require(binary.tiffRepresentation)
    #expect(binary.size == NSSize(width: 1024, height: 1024))
    #expect(firstData.count > 1000)
    #expect(firstData != next.tiffRepresentation)
    #expect(firstData != analog.tiffRepresentation)
}

@Test @MainActor func appIconFailureDoesNotPersistAndLiveDockNeverRewritesFinderIcon() throws {
    let suite = "MacToolboxTests.Icons.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let app = root.appendingPathComponent("Fixture.app")
    let contents = app.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist: [String: String] = ["CFBundleIdentifier": "test.mac-toolbox.icons", "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0"]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
    let bundle = try #require(Bundle(url: app))
    var allowWrite = false, finderWrites = 0, dockWrites = 0
    var removedCustomIcon = false
    var policies: [Bool] = []
    let options = AppIconOptions(defaults: defaults, bundle: bundle, writeFinderIcon: { image, url in
        #expect(url.standardizedFileURL.path == app.standardizedFileURL.path)
        finderWrites += 1; removedCustomIcon = image == nil
        return allowWrite
    }, writeDockIcon: { _ in dockWrites += 1 }, setDockVisibility: { policies.append($0) })
    options.start()
    options.apply(.binaryClock)
    #expect(options.style == .original && finderWrites == 1)
    #expect(defaults.string(forKey: "toolboxAppIcon") == nil)
    #expect(options.status.contains("could not update"))
    allowWrite = true
    options.apply(.binaryClock)
    #expect(options.style == .binaryClock && finderWrites == 2)
    #expect(defaults.string(forKey: "toolboxAppIcon") == "Binary Clock")
    options.showInDock = true
    #expect(policies == [false, true])
    let date = ToolboxIconArtwork.previewDate
    options.refreshDock(at: date)
    let written = dockWrites
    options.refreshDock(at: date.addingTimeInterval(0.5))
    #expect(dockWrites == written)
    options.refreshDock(at: date.addingTimeInterval(1))
    #expect(dockWrites == written + 1 && finderWrites == 2)
    options.apply(.original)
    #expect(options.style == .original && removedCustomIcon && finderWrites == 3)
}

@Test func settingsBackupKeepsIconOptionsAndAcceptsOlderExports() throws {
    var settings = ToolboxSettings()
    settings.appIconStyle = ToolboxIconStyle.binaryClock.rawValue
    settings.showAppInDock = true
    let data = try JSONEncoder().encode(settings)
    let decoded = try JSONDecoder().decode(ToolboxSettings.self, from: data)
    #expect(decoded.appIconStyle == "Binary Clock" && decoded.showAppInDock == true)
    var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    old.removeValue(forKey: "appIconStyle"); old.removeValue(forKey: "showAppInDock")
    let compatible = try JSONDecoder().decode(ToolboxSettings.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(compatible.appIconStyle == nil && compatible.showAppInDock == nil)
}
