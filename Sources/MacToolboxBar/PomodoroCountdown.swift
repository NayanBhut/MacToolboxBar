import Foundation

struct PomodoroCountdown {
    private var remaining: Duration
    private var deadline: ContinuousClock.Instant?
    var running: Bool { deadline != nil }
    init(seconds: Int) { remaining = .seconds(max(0, seconds)) }
    private func duration(at now: ContinuousClock.Instant) -> Duration {
        max(.zero, deadline.map { now.duration(to: $0) } ?? remaining)
    }
    func secondsLeft(at now: ContinuousClock.Instant = .now) -> Int {
        let parts = duration(at: now).components
        return Int(clamping: parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }
    mutating func resume(at now: ContinuousClock.Instant = .now) {
        guard deadline == nil, remaining > .zero else { return }
        deadline = now.advanced(by: remaining)
    }
    mutating func pause(at now: ContinuousClock.Instant = .now) {
        remaining = duration(at: now); deadline = nil
    }
    mutating func reset(seconds: Int) { remaining = .seconds(max(0, seconds)); deadline = nil }
    mutating func add(seconds: Int, at now: ContinuousClock.Instant = .now) {
        let extended = min(.seconds(86400), duration(at: now) + .seconds(max(0, seconds)))
        if deadline != nil { deadline = now.advanced(by: extended) } else { remaining = extended }
    }
}
