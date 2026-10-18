import Foundation
import Testing
@testable import MacToolboxBar

@Test func webKitIsNotAutomaticallySafari() {
    let processes = BrowserTabsModule.parseProcesses("""
      100 1 1024 1.5 /System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari
      101 1 2048 2.0 /System/Library/Frameworks/WebKit.framework/com.apple.WebKit.WebContent
      102 100 4096 3.0 /System/Library/Frameworks/WebKit.framework/com.apple.WebKit.Networking
      103 1 100 0.1 /Applications/Some Other App.app/Contents/MacOS/App
    """)
    #expect(processes.count == 3)
    #expect(processes.first { $0.id == 101 }?.browser == nil)
    #expect(processes.first { $0.id == 102 }?.browser == "safari")
    #expect(processes.first { $0.id == 102 }?.bytes == 4_194_304)
    #expect(processes.first { $0.id == 102 }?.role == "Network")
}

@Test func ownershipFollowsProcessTreeRegardlessOfRowOrder() {
    let processes = BrowserTabsModule.parseProcesses("""
    30 20 1024 2 /usr/libexec/helper
    20 10 2048 3 /usr/libexec/service
    10 1 4096 4 /Applications/Brave Browser.app/Contents/MacOS/Brave Browser
    40 1 512 0 /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)
    garbage
    50 1 not-a-number 2 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
    """)
    #expect(processes.count == 4)
    #expect(processes.first { $0.id == 30 }?.browser == "brave")
    #expect(processes.first { $0.id == 40 }?.role == "Web content")
    #expect(processes.first { $0.id == 40 }?.browser == "chrome")
    #expect(processes.first?.id == 10)
}

@Test func browserJSONPreservesControlCharactersAndUnicode() throws {
    let tab = BrowserTabItem(id: "chrome-1-2", browser: "chrome", windowID: 1, tabIndex: 1, nativeID: 2,
                             title: "Hello\t世界\n\"quoted\"", url: "https://example.com/?q=a%09b")
    let roundTrip = try JSONDecoder().decode(BrowserTabItem.self, from: JSONEncoder().encode(tab))
    #expect(roundTrip == tab)
    #expect(roundTrip.domain == "example.com")
}

@Test func commandReportsFailuresAndTimeouts() {
    let failed = DiagnosticCommand.run("/usr/bin/false")
    #expect(!failed.succeeded)
    #expect(failed.exitCode != 0)
    let start = Date()
    let timeout = DiagnosticCommand.run("/bin/sleep", ["4"], timeout: 0.1)
    #expect(timeout.timedOut)
    #expect(!timeout.succeeded)
    #expect(Date().timeIntervalSince(start) < 2)
}

@Test func commandDrainsLargeOutputWithoutBlocking() {
    let result = DiagnosticCommand.run("/usr/bin/seq", ["1", "30000"])
    #expect(result.succeeded)
    #expect(result.output.hasSuffix("30000"))
}

@Test @MainActor func passwordReportDoesNotExposePassword() {
    let module = PasswordGeneratorModule()
    module.password = "SECRET-PASSWORD-FOR-TEST"
    let sections = ToolDetailsModel.snapshot(module)
    let report = sections.map(\.text).joined()
    #expect(!report.contains(module.password))
    #expect(report.contains("Alphabet size: 62"))
}

@Test @MainActor func emptyMeasurementsAreExplicit() {
    let sections = ToolDetailsModel.snapshot(DiskUsageModule())
    #expect(sections.contains { $0.text.contains("No results in the card yet") })
}

@Test func invalidDebuggingPortIsReported() async {
    let result = await BrowserHeapReader.read(tabs: [], ports: ["chrome": 0])
    #expect(result.heaps.isEmpty)
    #expect(result.messages.contains { $0.contains("between 1 and 65535") })
}

@Test func appleEventIdentifiersMayBeNumericStrings() throws {
    let json = #"[{"id":"brave-123-456","browser":"brave","windowID":"123","tabIndex":1,"nativeID":"456","title":"Tab","url":"https://example.com"}]"#
    let tabs = try JSONDecoder().decode([BrowserTabItem].self, from: Data(json.utf8))
    #expect(tabs[0].windowID == 123)
    #expect(tabs[0].nativeID == 456)
}

@Test func safariJSONCanRoundTripWithoutNativeID() throws {
    let tab = BrowserTabItem(id: "safari-1-1", browser: "safari", windowID: 1, tabIndex: 1, nativeID: nil, title: "Tab", url: "about:blank")
    #expect(try JSONDecoder().decode(BrowserTabItem.self, from: JSONEncoder().encode(tab)) == tab)
}

@Test func connectedHeapUsesRealProtocolAndRejectsAmbiguousTabs() async throws {
    let portFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let fixture = try #require(Bundle.module.url(forResource: "cdp_fixture", withExtension: "py", subdirectory: "Fixtures"))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = [fixture.path, portFile.path]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer {
        if process.isRunning { process.terminate(); process.waitUntilExit() }
        try? FileManager.default.removeItem(at: portFile)
    }
    for _ in 0..<100 {
        if FileManager.default.fileExists(atPath: portFile.path) { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    let port = try #require(Int(String(contentsOf: portFile, encoding: .utf8)))
    let tabs = [
        BrowserTabItem(id: "one", browser: "chrome", windowID: 1, tabIndex: 1, nativeID: 1, title: "One", url: "https://example.com"),
        BrowserTabItem(id: "two", browser: "chrome", windowID: 1, tabIndex: 2, nativeID: 2, title: "Two", url: "https://duplicate.test"),
        BrowserTabItem(id: "three", browser: "chrome", windowID: 1, tabIndex: 3, nativeID: 3, title: "Three", url: "https://duplicate.test")
    ]
    let readings = await BrowserHeapReader.read(tabs: tabs, ports: ["chrome": port])
    #expect(readings.heaps.count == 1)
    #expect(readings.heaps["one"]?.used == 1_048_576)
    #expect(readings.heaps["one"]?.allocated == 2_097_152)
    #expect(readings.heaps["one"]?.nodes == 17)
    #expect(readings.heaps["two"] == nil)
    #expect(readings.heaps["three"] == nil)
}

@Test @MainActor func sampledBrowserWithNoDuplicatesIsNotUnmeasured() {
    let module = BrowserTabsModule()
    module.sampledAt = Date()
    let sections = ToolDetailsModel.snapshot(module)
    #expect(sections.first { $0.title == "Duplicate URLs" }?.text == "No duplicate URLs in the latest browser sample.")
    #expect(sections.first?.title == "Browser sample")
}
