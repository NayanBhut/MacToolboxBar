import AppKit
import Darwin
import Foundation
import Testing
@testable import MacToolboxBar

private func withFileFixture(_ run: (URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try run(root)
}

@Test @MainActor func dataEditorDisablesSmartSubstitutionsAndNewIconsExist() {
    let view = PlainTextEditor.makeTextView()
    #expect(view.enabledTextCheckingTypes == 0)
    #expect(!view.isAutomaticTextCompletionEnabled)
    #expect(!view.isAutomaticQuoteSubstitutionEnabled)
    #expect(!view.isAutomaticDashSubstitutionEnabled)
    #expect(!view.isAutomaticSpellingCorrectionEnabled)
    #expect(!view.isAutomaticTextReplacementEnabled)
    view.string = "alpha  \n\"quoted\",value"
    #expect(view.string == "alpha  \n\"quoted\",value")
    view.string = "alpha"
    view.setSelectedRange(NSRange(location: 5, length: 0))
    let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
    view.keyDown(with: space)
    view.keyDown(with: space)
    #expect(view.string == "alpha  ")
    let modules: [any Module] = [FileUseModule(), ChecksumModule(), FileCompareModule(), BulkRenameModule(), StorageExplorerModule(), TextWorkbenchModule()]
    #expect(modules.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil })
}

@Test func streamedChecksumsMatchPublishedABCValuesAndRejectWrongExpectedHash() throws {
    try withFileFixture { root in
        let file = root.appendingPathComponent("input.bin")
        try Data("abc".utf8).write(to: file)
        let value = try FileChecksum.digest(file.path)
        #expect(value.bytes == 3)
        #expect(value.sha256 == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(value.md5 == "900150983cd24fb0d6963f7d28e17f72")
        #expect(value.sha512 == "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f")
        #expect(FileChecksum.verification(value.sha256.uppercased(), actual: value).hasPrefix("MATCH"))
        #expect(FileChecksum.verification(String(repeating: "0", count: 64), actual: value).hasPrefix("MISMATCH"))
        #expect(FileChecksum.verification("not a hash", actual: value).hasPrefix("Enter"))
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: (any Error).self) { try FileChecksum.digest(link.path) }
        let fifo = root.appendingPathComponent("fifo")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        #expect(throws: (any Error).self) { try FileChecksum.digest(fifo.path) }
    }
}

@Test func comparisonHandlesDifferencesWhitespaceBinaryAndOptionLikeFilenames() throws {
    try withFileFixture { root in
        let left = root.appendingPathComponent("-left file")
        let right = root.appendingPathComponent("right file")
        try Data("hello world\n".utf8).write(to: left)
        try Data("hello  world\n".utf8).write(to: right)
        #expect(try FileCompareEngine.compare(left.path, right.path, ignoreWhitespace: false).output.contains("+hello  world"))
        #expect(try FileCompareEngine.compare(left.path, right.path, ignoreWhitespace: true).summary.contains("No differences"))
        try Data([0, 1, 2, 0]).write(to: left)
        try Data([0, 1, 3, 0]).write(to: right)
        #expect(try FileCompareEngine.compare(left.path, right.path, ignoreWhitespace: false).summary == "Files differ.")
    }
}

@Test func fileUseParserRetainsDescriptorsWithoutMergingProcesses() {
    let rows = FileUseCollector.parse("p123\ncfirst process\nf5\nar\nn/tmp/a b\nf6\nau\nn/tmp/c\np456\ncsecond\nf7\naw\nn/tmp/d\n")
    #expect(rows.count == 3)
    #expect(rows[0].pid == "123" && rows[0].name == "/tmp/a b" && rows[0].access == "r")
    #expect(rows[1].descriptor == "6" && rows[1].command == "first process")
    #expect(rows[2].pid == "456" && rows[2].access == "w")
}

@Test func nativeFileUseFindsOurOwnOpenFile() throws {
    try withFileFixture { root in
        let file = root.appendingPathComponent("held file.txt")
        try Data("open".utf8).write(to: file)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let report = FileUseCollector.collect(InspectionRequest(path: file.path))
        #expect(report.sections.first?.text.contains("PID \(getpid())") == true)
    }
}

@Test func csvParserHandlesMultilineQuotesBOMAndRejectsMalformedRows() throws {
    let rows = try TextWorkbench.csvRows("\u{FEFF}name,note\r\n\"A,B\",\"one\r\ntwo \"\"quoted\"\"\"\r\n")
    #expect(rows == [["name", "note"], ["A,B", "one\r\ntwo \"quoted\""]])
    #expect(throws: (any Error).self) { try TextWorkbench.csvRows("a,\"unfinished") }
    #expect(throws: (any Error).self) { try TextWorkbench.transform("a,a\n1,2", using: .csvJSON) }
    #expect(throws: (any Error).self) { try TextWorkbench.transform("a,b\n1", using: .csvJSON) }
    let value = try TextWorkbench.transform("name,note\n\"A,B\",\"hello\"\n", using: .csvJSON)
    let decoded = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? [[String: String]]
    #expect(decoded == [["name": "A,B", "note": "hello"]])
    let export = try TextWorkbench.transform("[{\"a\":\"=SUM(A1)\",\"b\":\"x,y\"}]", using: .jsonCSV)
    #expect(export.contains("\"'=SUM(A1)\"")); #expect(export.contains("\"x,y\""))
}

@Test func textTransformsPreserveFirstOccurrenceOrderAndRespectBounds() throws {
    #expect(try TextWorkbench.transform("b\na\nb", using: .unique) == "b\na")
    #expect(try TextWorkbench.transform(" b \r\n a ", using: .trim) == "b\na")
    #expect(try TextWorkbench.transform("b\na", using: .sort) == "a\nb")
    #expect(throws: (any Error).self) { try TextWorkbench.transform(String(repeating: "x", count: TextWorkbench.byteLimit + 1), using: .trim) }
}

@Test func storageTreeCountsHardLinksOnceAndDoesNotFollowSymlinks() throws {
    try withFileFixture { root in
        let folder = root.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("data")
        try Data(repeating: 1, count: 10000).write(to: file)
        try FileManager.default.linkItem(at: file, to: folder.appendingPathComponent("hardlink"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("symlink"), withDestinationURL: file)
        try Data("abc".utf8).write(to: root.appendingPathComponent(".hidden"))
        let tree = try StorageTreeScanner.scan(root.path)
        #expect(tree.entries[tree.root]?.logical == 10003)
        #expect(tree.entries[tree.root]?.files == 3)
        #expect(tree.notices.contains { $0.contains("symbolic links") })
        let physicalFolder = try #require(StorageTreeScanner.rootPath(folder.path))
        #expect(tree.children(tree.root).contains { $0.directory && $0.path == physicalFolder })
        #expect(tree.entries.values.allSatisfy { tree.entries[$0.parent] != nil })
        let limited = try StorageTreeScanner.scan(root.path, limit: 1)
        #expect(limited.notices.contains { $0.contains("Scan limit reached") })
    }
}

@Test func renamePreviewsApplyAndUndoWithoutOverwritingOccupiedPaths() throws {
    try withFileFixture { root in
        let first = root.appendingPathComponent("a.txt"); let second = root.appendingPathComponent("b.txt")
        try Data("first".utf8).write(to: first); try Data("second".utf8).write(to: second)
        let plan = BulkRenameEngine.plan([first.path, second.path], options: RenameOptions(prefix: "new-", number: true))
        #expect(plan.allSatisfy { $0.problem == nil }); #expect(plan[0].destination.hasSuffix("new-001_a.txt"))
        let result = BulkRenameEngine.apply(plan)
        #expect(result.outstanding.count == 2)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        let undone = BulkRenameEngine.undo(result.outstanding)
        #expect(undone.outstanding.isEmpty)
        #expect(try String(contentsOf: first, encoding: .utf8) == "first")
        let occupied = root.appendingPathComponent("new-a.txt")
        try Data("keep me".utf8).write(to: occupied)
        let conflict = BulkRenameEngine.plan([first.path], options: RenameOptions(prefix: "new-"))
        #expect(conflict[0].problem != nil)
        #expect(BulkRenameEngine.apply(conflict).outstanding.isEmpty)
        #expect(throws: (any Error).self) { try BulkRenameEngine.move(first.path, occupied.path, expected: FileStamp.read(first.path)) }
        #expect(try String(contentsOf: occupied, encoding: .utf8) == "keep me")
        #expect(BulkRenameEngine.plan([first.path], options: RenameOptions(prefix: "../"))[0].problem != nil)
    }
}

@Test func renameRefusesAChangedSourceAndUndoRefusesNewOriginalContents() throws {
    try withFileFixture { root in
        let file = root.appendingPathComponent("data.txt")
        try Data("old".utf8).write(to: file)
        let plan = BulkRenameEngine.plan([file.path], options: RenameOptions(prefix: "new-"))
        try Data("changed".utf8).write(to: file)
        #expect(BulkRenameEngine.apply(plan).outstanding.isEmpty)
        let fresh = BulkRenameEngine.plan([file.path], options: RenameOptions(prefix: "new-"))
        let result = BulkRenameEngine.apply(fresh)
        try Data("replacement".utf8).write(to: file)
        #expect(BulkRenameEngine.undo(result.outstanding).outstanding.count == 1)
        #expect(try String(contentsOf: file, encoding: .utf8) == "replacement")
    }
}

@Test @MainActor func toolJobsDiscardSupersededResultsAndDetailsOmitTextContents() async throws {
    let job = ToolJob<String>()
    job.run { Thread.sleep(forTimeInterval: 0.1); return "stale" }
    job.run { "latest" }
    try await Task.sleep(for: .milliseconds(250))
    #expect(job.result == "latest"); #expect(!job.running)
    let module = TextWorkbenchModule()
    module.input = "private transformation input"
    module.job.result = "private transformed output"
    let report = ToolDetailsModel.snapshot(module).map(\.text).joined()
    #expect(!report.contains(module.input)); #expect(!report.contains(module.job.result!))
    module.input = "changed input"
    #expect(module.job.result == nil)
    let compare = FileCompareModule()
    compare.job.result = FileComparison(summary: "previous", output: "old diff", limited: false)
    compare.right = "/changed/path"
    #expect(compare.job.result == nil)
}
