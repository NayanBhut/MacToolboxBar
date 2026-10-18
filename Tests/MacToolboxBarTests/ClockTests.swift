import Foundation
import Testing
@testable import MacToolboxBar

@Test func clockTicksAlignWithSecondsRegardlessOfLaunchPhase() {
    for fraction in [0.0, 0.01, 0.2, 0.5, 0.9, 0.999] {
        let now = Date(timeIntervalSince1970: 1_800_000_000 + fraction)
        let next = ClockBoundary.next(after: now).timeIntervalSince1970
        #expect(abs(next - 1_800_000_001.002) < 0.00001)
    }
}

@Test func delayedClockCallbacksSkipMissedSecondsAndReanchor() {
    let late = Date(timeIntervalSince1970: 1_800_000_061.85)
    #expect(abs(ClockBoundary.next(after: late).timeIntervalSince1970 - 1_800_000_062.002) < 0.00001)
}

@Test @MainActor func tickerRefreshesImmediatelyOnStartAndResyncAndStopsCleanly() {
    let ticker = WallClockTicker()
    var samples: [Date] = []
    ticker.start { samples.append($0) }
    #expect(samples.count == 1)
    #expect(ticker.nextFireDate != nil)
    ticker.resynchronize()
    #expect(samples.count == 2)
    #expect(ticker.nextFireDate!.timeIntervalSinceNow <= 1.003)
    ticker.stop(); ticker.resynchronize()
    #expect(ticker.nextFireDate == nil); #expect(samples.count == 2)
}

@Test @MainActor func clockFormatterUsesActualDateWithoutOneSecondAdjustment() throws {
    let suite = "MacToolboxTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let module = MenuBarClockModule(defaults: defaults)
    module.formatIndex = 1
    let date = Date(timeIntervalSince1970: 1_800_000_000.25)
    let formatter = DateFormatter(); formatter.dateFormat = "HH:mm:ss"
    formatter.timeZone = .autoupdatingCurrent; formatter.locale = .autoupdatingCurrent
    #expect(module.text(at: date) == formatter.string(from: date))
    #expect(module.text(at: date) != formatter.string(from: date.addingTimeInterval(1)))
    module.formatIndex = -1
    #expect(!module.text(at: date).isEmpty)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACTOOLBOX_CLOCK_SMOKE"] == "1"))
@MainActor func wallClockTicksNearSystemSecondBoundaries() async throws {
    let ticker = WallClockTicker()
    var samples: [Date] = []
    ticker.start { samples.append($0) }
    defer { ticker.stop() }
    try await Task.sleep(for: .milliseconds(3200))
    let offsets = samples.dropFirst().map { $0.timeIntervalSince1970 - floor($0.timeIntervalSince1970) }
    #expect(offsets.count >= 3)
    #expect(offsets.allSatisfy { $0 < 0.25 })
    print("Wall-clock tick offsets after the system second: \(offsets.map { String(format: "%.1f ms", $0 * 1000) }.joined(separator: ", "))")
}
