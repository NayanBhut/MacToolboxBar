import AppKit
import Darwin
import Foundation
import SwiftUI
import Testing
@testable import MacToolboxBar

@MainActor private final class CountingModule: Module {
    let id: String
    let title = "Test"
    let symbol = "checkmark"
    let defaultPresets: Set<Preset> = []
    var menuBarTitle: String { "" }
    var view: AnyView { AnyView(EmptyView()) }
    var starts = 0; var stops = 0
    init(_ id: String) { self.id = id }
    func commands() -> [Command] { [] }
    func start() { starts += 1 }
    func stop() { stops += 1 }
}

@Test @MainActor func togglingOneToolDoesNotRestartOthers() throws {
    let suite = "MacToolboxTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["first"], forKey: "enabledModules")
    let first = CountingModule("first"); let second = CountingModule("second")
    let state = AppState(defaults: defaults, modules: [first, second])
    #expect(first.starts == 1); #expect(second.starts == 0)
    state.toggle("second", true); state.toggle("second", true)
    #expect(first.starts == 1); #expect(second.starts == 1)
    state.toggle("second", false); state.toggle("second", false)
    #expect(first.stops == 0); #expect(second.stops == 1)
    state.stopAll()
    #expect(first.stops == 1); #expect(second.stops == 1)
}

@Test func intervalRatesHandleResetsAndMulticoreCPU() {
    #expect(ResourceRates.cpu(current: 5_000_000_000, previous: 1_000_000_000, elapsed: 2) == 200)
    #expect(ResourceRates.cpu(current: 1, previous: 2, elapsed: 2) == nil)
    #expect(ResourceRates.perSecond(current: 10, previous: 0, elapsed: 0) == nil)
    #expect(ResourceRates.perSecond(current: 20, previous: 10, elapsed: 2) == 5)
}

@Test func nativeResourceSamplingIncludesOurProcess() throws {
    let own = try #require(OwnResourceSample.read())
    #expect(own.resident > 0); #expect(own.footprint > 0)
    let process = try #require(ProcessResourceSample.read().items.first { $0.item.pid == getpid() })
    #expect(process.started > 0); #expect(process.item.residentBytes > 0)
}

@Test func browserMemoryParsingAndMatchingRefusesAmbiguity() {
    func tab(_ id: String, _ title: String) -> BrowserTabItem {
        BrowserTabItem(id: id, browser: "brave", windowID: 1, tabIndex: 1, nativeID: 1, title: title, url: "https://example.com")
    }
    let unique = tab("one", "Unique")
    let duplicates = [tab("two", "Duplicate"), tab("three", "Duplicate")]
    let labels = ["Unique - Memory usage - 72.1 MB", "Duplicate - Memory usage - 100 MB"]
    let result = BrowserTabMemoryReader.match(labels, tabs: [unique] + duplicates, browser: "brave")
    #expect(result.count == 1); #expect(result["one"]?.bytes == 72_100_000)
    #expect(BrowserTabMemoryReader.parse("Title - Memory usage - nan MB") == nil)
    #expect(BrowserTabMemoryReader.parse("Title - Memory usage - -1 MB") == nil)
    #expect(BrowserTabMemoryReader.parse("Title - Memory usage - 72 MB extra") == nil)
    #expect(BrowserTabMemoryReader.match(labels + [labels[0]], tabs: [unique], browser: "brave").isEmpty)
}

@Test func uninstallPathsRejectUnsafeBundleIDsAndSymlinks() throws {
    #expect(UninstallPlan.paths(appPath: "/Apps/Test.app", bundleID: "../../Documents", home: "/home") == ["/Apps/Test.app"])
    #expect(UninstallPlan.paths(appPath: "/Apps/Test.app", bundleID: "com..app", home: "/home").count == 1)
    let valid = UninstallPlan.paths(appPath: "/Apps/Test.app", bundleID: "com.example.App", home: "/home")
    #expect(valid.count == 6); #expect(!valid.contains { $0.contains("Group Containers") })
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let original = root.appendingPathComponent("original")
    try Data("test".utf8).write(to: original)
    let link = root.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
    #expect(FileIdentity.read(original.path) != nil); #expect(FileIdentity.read(link.path) == nil)
    let wrong = UninstallCandidate(path: original.path, identity: FileIdentity(device: -1, inode: 0), bytes: nil)
    let result = UninstallPlan.trash([wrong])
    #expect(result.items.isEmpty); #expect(result.errors.count == 1)
    #expect(FileManager.default.fileExists(atPath: original.path))
}

@Test func reportHistoryBoundsAndRoundTripsStructuredValues() throws {
    let report = InspectionReport(summary: "Test", sections: [InspectionSection(title: "Detail", text: "value")])
    let entries = (0..<12).map { _ in InspectionHistoryEntry(id: UUID(), date: Date(), request: InspectionRequest(path: "/project"), report: report) }
    let bounded = InspectionArchive.bounded(entries)
    #expect(bounded.count == 10)
    let restored = try JSONDecoder().decode([InspectionHistoryEntry].self, from: JSONEncoder().encode(bounded))
    #expect(restored[0].request.path == "/project"); #expect(restored[0].report.text == report.text)
    #expect(InspectionArchive.comparison(report, report).contains("No report text changed"))
    #expect(InspectionArchive.comparison(report, InspectionReport(summary: "Changed")).contains("After: Changed"))
}

@Test func startupExecutableUsesLaunchdProgramPrecedence() {
    #expect(StartupInspectorCollector.executable(["Program": "/bin/first", "ProgramArguments": ["/bin/second"]]) == "/bin/first")
    #expect(StartupInspectorCollector.executable(["ProgramArguments": ["/bin/second", "--secret"]]) == "/bin/second")
    #expect(StartupInspectorCollector.executable([:]) == nil)
    #expect(!StartupInspectorCollector.signing("/this/does/not/exist").isEmpty)
}

@Test func displayDimmingNeverRequestsBlackOrInvalidValues() {
    #expect(DisplayGamma.boundedLevel(0) == 0.25)
    #expect(DisplayGamma.boundedLevel(.nan) == 1)
    #expect(DisplayGamma.boundedLevel(2) == 1)
}
