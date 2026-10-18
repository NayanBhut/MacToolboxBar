import Darwin
import Foundation
import Testing
@testable import MacToolboxBar

@Test func systemMemoryAccountsForInactiveAnonymousPagesAndCachedMemory() {
    var stats = vm_statistics64()
    stats.internal_page_count = 45; stats.purgeable_count = 5
    stats.external_page_count = 20; stats.free_count = 8; stats.speculative_count = 3
    stats.wire_count = 10; stats.compressor_page_count = 12
    let sample = SystemMemorySample(stats: stats, pageSize: 16384, total: 100 * 16384)
    #expect(sample.app == 40 * 16384)
    #expect(sample.cached == 25 * 16384)
    #expect(sample.free == 5 * 16384)
    #expect(sample.used == 70 * 16384)
    #expect(sample.other == 8 * 16384)
    #expect(sample.app + sample.wired + sample.compressed + sample.other == sample.used)
    #expect(sample.used + sample.cached + sample.free == sample.total)
    stats.speculative_count = 10; stats.purgeable_count = 50
    let racing = SystemMemorySample(stats: stats, pageSize: 16384, total: 100 * 16384)
    #expect(racing.free == 0 && racing.app == 0)
    #expect(racing.used <= racing.total)
}

@Test func nativeMemoryFootprintAndVMReadingsAreAvailable() throws {
    let sample = try #require(SystemMemorySample.read())
    #expect(sample.total == ProcessInfo.processInfo.physicalMemory)
    #expect(sample.used + sample.cached + sample.free == sample.total)
    let own = try #require(ProcessResourceSample.read().items.first { $0.item.pid == getpid() })
    #expect(try #require(own.item.footprintBytes) > 0)
    print("RAM used \(Double(sample.used) / 1073741824) GiB; app \(Double(sample.app) / 1073741824), wired \(Double(sample.wired) / 1073741824), compressed \(Double(sample.compressed) / 1073741824), other \(Double(sample.other) / 1073741824)")
}

@Test func countdownPreservesSubsecondsAcrossPauseAndCatchesUpAfterDelays() {
    let now = ContinuousClock.now
    var countdown = PomodoroCountdown(seconds: 90)
    countdown.resume(at: now)
    #expect(countdown.secondsLeft(at: now.advanced(by: .milliseconds(250))) == 90)
    countdown.pause(at: now.advanced(by: .milliseconds(15250)))
    #expect(!countdown.running)
    #expect(countdown.secondsLeft(at: now.advanced(by: .seconds(100))) == 75)
    countdown.resume(at: now.advanced(by: .seconds(100)))
    #expect(countdown.secondsLeft(at: now.advanced(by: .seconds(110))) == 65)
    countdown.add(seconds: 300, at: now.advanced(by: .seconds(110)))
    #expect(countdown.secondsLeft(at: now.advanced(by: .seconds(110))) == 365)
    #expect(countdown.secondsLeft(at: now.advanced(by: .seconds(1000))) == 0)
    countdown.pause(at: now.advanced(by: .seconds(1000)))
    countdown.reset(seconds: 123)
    #expect(countdown.secondsLeft() == 123 && !countdown.running)
}

@Test @MainActor func pomodoroAcceptsCustomDurationsAndResetUsesSelection() throws {
    let suite = "MacToolboxTests.Pomodoro.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let module = PomodoroModule(defaults: defaults)
    defer { module.stop() }
    module.durationMinutes = "1"; module.durationSeconds = "30"; module.setDuration()
    #expect(module.secondsLeft == 90 && module.configuredSeconds == 90)
    module.startTimer(); module.addFiveMinutes()
    #expect(module.running && module.secondsLeft == 390)
    module.stop()
    #expect(!module.running)
    module.reset()
    #expect(module.secondsLeft == 90)
    module.durationMinutes = "0"; module.durationSeconds = "0"; module.setDuration()
    #expect(module.configuredSeconds == 90 && module.secondsLeft == 90)
    module.durationSeconds = "60"; module.setDuration()
    #expect(module.configuredSeconds == 90)
    module.durationMinutes = "999999999999999999999999999"; module.setDuration()
    #expect(module.configuredSeconds == 90)
    let restored = PomodoroModule(defaults: defaults)
    #expect(restored.configuredSeconds == 90 && !restored.running)
}
