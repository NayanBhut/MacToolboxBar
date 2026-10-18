import AppKit
import Foundation
import Testing
@testable import MacToolboxBar

@Test func clipboardPrivacyMarkersAndAppExclusions() {
    #expect(ClipboardModule.excludes(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"], app: nil, exclusions: ""))
    #expect(ClipboardModule.excludes(types: [], app: "COM.Example.Vault", exclusions: "com.other.app, com.example.vault\ncom.more.app"))
    #expect(!ClipboardModule.excludes(types: ["public.utf8-plain-text"], app: "com.example.writer", exclusions: "com.example.vault"))
}

@Test @MainActor func pausedAndSkippedClipboardChangesAreNeverBackfilled() throws {
    let suite = "MacToolboxTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let board = NSPasteboard(name: .init(suite))
    defer { board.releaseGlobally() }
    let module = ClipboardModule(defaults: defaults, pasteboard: board)
    func copy(_ text: String, privateCopy: Bool = false) {
        board.clearContents(); board.setString(text, forType: .string)
        if privateCopy { board.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        module.poll(sourceApp: "test.writer")
    }
    copy("secret", privateCopy: true)
    module.paused = true; copy("paused")
    module.paused = false; module.poll(sourceApp: "test.writer")
    module.skipNext = true; copy("skip")
    copy("allowed")
    #expect(module.items == ["allowed"])
    #expect(!module.skipNext)
    module.togglePin("pin only"); module.query = "pin"
    #expect(module.searchResults == ["pin only"])
    let generator = PasswordGeneratorModule()
    generator.password = "generated test value"
    generator.copy(to: board)
    module.query = ""
    module.poll(sourceApp: "test.writer")
    #expect(module.items == ["allowed"])
}
