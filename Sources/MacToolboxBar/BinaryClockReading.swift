import AppKit

struct BinaryClockReading: Equatable {
    let hour: Int
    let minute: Int
    let second: Int
    let period: String
    var digits: [Int] { [hour / 10, hour % 10, minute / 10, minute % 10, second / 10, second % 10] }
    var text: String { String(format: "%02d:%02d:%02d", hour, minute, second) + (period.isEmpty ? "" : " " + period) }
    static let weights = [8, 4, 2, 1]
    static func isLit(_ digit: Int, weight: Int) -> Bool { digit & weight != 0 }
    init(date: Date, use24Hour: Bool, calendar: Calendar = .autoupdatingCurrent) {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hours = parts.hour ?? 0
        hour = use24Hour ? hours : (hours % 12 == 0 ? 12 : hours % 12)
        minute = parts.minute ?? 0; second = parts.second ?? 0
        period = use24Hour ? "" : (hours < 12 ? "AM" : "PM")
    }

    @MainActor func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 30, height: 18), flipped: false) { _ in
            for (column, digit) in digits.enumerated() {
                for (row, weight) in Self.weights.enumerated() {
                    let rect = NSRect(x: 1 + Double(column) * 4.5 + Double(column / 2), y: 13 - Double(row) * 4, width: 2.8, height: 2.8)
                    let path = NSBezierPath(roundedRect: rect, xRadius: 0.5, yRadius: 0.5)
                    if Self.isLit(digit, weight: weight) {
                        NSColor.black.setFill(); path.fill()
                    } else {
                        NSColor.black.withAlphaComponent(0.28).setStroke(); path.lineWidth = 0.5; path.stroke()
                    }
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Binary clock, \(text)"
        return image
    }
}

