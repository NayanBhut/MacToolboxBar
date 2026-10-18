import AppKit
import Foundation
import Testing
import SwiftUI
@testable import MacToolboxBar

@Test @MainActor func compactBinaryClockStaysWithinItsSmallWindow() {
    let reading = BinaryClockReading(date: ToolboxIconArtwork.previewDate, use24Hour: false)
    let board = NSHostingView(rootView: BinaryClockBoard(reading: reading, color: .blue).frame(width: 184).fixedSize(horizontal: false, vertical: true))
    board.layoutSubtreeIfNeeded()
    #expect(board.fittingSize.width <= 184)
    #expect(board.fittingSize.height <= 120)
    let module = BinaryClockModule()
    let desktop = NSHostingView(rootView: BinaryClockDesktopView(module: module))
    desktop.layoutSubtreeIfNeeded()
    #expect(desktop.fittingSize == NSSize(width: 200, height: 184))
}

@Test func binaryClockDigitsReconstructEveryDecimalDigit() {
    for digit in 0...9 {
        let litWeights = BinaryClockReading.weights.filter { BinaryClockReading.isLit(digit, weight: $0) }
        #expect(litWeights.reduce(0, +) == digit)
    }
}

@Test func binaryClockHandlesMidnightNoonAndTimeZonesWithoutAddingASecond() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 0, minute: 0, second: 0)))
    let twelve = BinaryClockReading(date: midnight, use24Hour: false, calendar: calendar)
    #expect(twelve.text == "12:00:00 AM")
    #expect(twelve.digits == [1, 2, 0, 0, 0, 0])
    #expect(BinaryClockReading(date: midnight, use24Hour: true, calendar: calendar).text == "00:00:00")
    #expect(BinaryClockReading(date: midnight.addingTimeInterval(12 * 3600), use24Hour: false, calendar: calendar).text == "12:00:00 PM")
    let lastSecond = midnight.addingTimeInterval(86399.9)
    #expect(BinaryClockReading(date: lastSecond, use24Hour: true, calendar: calendar).digits == [2, 3, 5, 9, 5, 9])
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
    #expect(BinaryClockReading(date: midnight, use24Hour: true, calendar: calendar).text == "05:30:00")
}

@Test func binaryStopwatchMeasuresElapsedTimeAcrossPausesAndMissedCallbacks() {
    let start = ContinuousClock.now
    var watch = BinaryStopwatch()
    watch.resume(at: start)
    watch.resume(at: start.advanced(by: .seconds(2)))
    #expect(watch.elapsed(at: start.advanced(by: .milliseconds(3800))) == .milliseconds(3800))
    watch.pause(at: start.advanced(by: .seconds(10)))
    watch.pause(at: start.advanced(by: .seconds(20)))
    #expect(watch.elapsed(at: start.advanced(by: .seconds(60))) == .seconds(10))
    watch.resume(at: start.advanced(by: .seconds(60)))
    #expect(BinaryStopwatch.text(watch.elapsed(at: start.advanced(by: .seconds(3723)))) == "01:01:13")
    watch.reset(at: start.advanced(by: .seconds(3800)))
    #expect(watch.isRunning)
    #expect(watch.elapsed(at: start.advanced(by: .seconds(3802))) == .seconds(2))
    watch.pause(at: start.advanced(by: .seconds(3802)))
    watch.reset()
    #expect(!watch.isRunning)
    #expect(watch.elapsed() == .zero)
    #expect(BinaryStopwatch.text(.seconds(360001)) == "100:00:01")
}

@Test @MainActor func binaryClockPreferencesLifecycleAndDetailsStayConsistent() throws {
    let suite = "MacToolboxTests.BinaryClock.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("Missing Color", forKey: "binaryClockColor")
    let module = BinaryClockModule(defaults: defaults)
    defer { module.stop() }
    #expect(module.colorName == "Text")
    #expect(BinaryClockPalette.names.count == 15)
    #expect(Set(BinaryClockPalette.names).count == 15)
    module.start()
    #expect(module.nextTick == nil)
    let first = UUID(), second = UUID()
    module.setVisible(first, true); module.setVisible(second, true)
    #expect(module.nextTick != nil)
    module.setVisible(first, false)
    #expect(module.nextTick != nil)
    module.setVisible(second, false)
    #expect(module.nextTick == nil)
    module.toggleStopwatch()
    #expect(module.stopwatch.isRunning && module.nextTick != nil)
    module.use24Hour = true; module.colorName = "Peach"; module.showInMenuBar = true
    let restored = BinaryClockModule(defaults: defaults)
    #expect(restored.use24Hour && restored.showInMenuBar && restored.colorName == "Peach")
    let image = module.reading.menuBarImage()
    #expect(image.isTemplate && image.size == NSSize(width: 30, height: 18))
    let details = ToolDetailsModel.snapshot(module).map(\.text).joined(separator: "\n")
    #expect(details.contains("ContinuousClock"))
    #expect(details.contains(module.reading.text))
    module.stop()
    #expect(!module.stopwatch.isRunning && module.nextTick == nil && !module.desktopVisible)
    module.toggleStopwatch()
    #expect(!module.stopwatch.isRunning)
    module.start()
    #expect(module.nextTick == nil)
}
