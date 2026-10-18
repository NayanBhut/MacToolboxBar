import Foundation

/// One wall-clock tick per second, anchored to the system second boundary.
/// Recomputing the next date after every callback avoids a launch-time phase
/// offset and catches up after a delayed run loop instead of counting ticks.
enum ClockBoundary {
    static func next(after date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970) + 1 + 0.002)
    }
}

@MainActor
final class WallClockTicker {
    private var timer: Timer?
    private var action: (@MainActor (Date) -> Void)?
    var nextFireDate: Date? { timer?.fireDate }

    func start(_ action: @escaping @MainActor (Date) -> Void) {
        self.action = action
        resynchronize()
    }
    func stop() { timer?.invalidate(); timer = nil; action = nil }
    func resynchronize() {
        timer?.invalidate(); timer = nil
        guard let action else { return }
        action(Date())
        schedule()
    }
    private func schedule() {
        guard action != nil else { return }
        let timer = Timer(fire: ClockBoundary.next(after: Date()), interval: 0, repeats: false) { [weak self] _ in
            // This timer is registered exclusively on the main run loop.
            MainActor.assumeIsolated { self?.resynchronize() }
        }
        timer.tolerance = 0
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
