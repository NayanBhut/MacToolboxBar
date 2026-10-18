import AppKit

enum ToolboxIconStyle: String, CaseIterable, Identifiable {
    case original = "Original"
    case clock = "Clock"
    case binaryClock = "Binary Clock"
    var id: String { rawValue }
}

/// Resolution-independent artwork shared by the app and icon asset generator.
enum ToolboxIconArtwork {
    static let previewDate = Date(timeIntervalSince1970: 37_476) // 10:24:36 UTC
    private static let ink = NSColor(srgbRed: 0.055, green: 0.11, blue: 0.18, alpha: 1)
    private static let cyan = NSColor(srgbRed: 0.16, green: 0.88, blue: 0.88, alpha: 1)

    static func image(_ style: ToolboxIconStyle, date: Date = previewDate, calendar: Calendar? = nil) -> NSImage {
        var zone = calendar ?? Calendar(identifier: .gregorian)
        if calendar == nil { zone.timeZone = TimeZone(secondsFromGMT: 0)! }
        let reading = BinaryClockReading(date: date, use24Hour: true, calendar: zone)
        return NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in
            drawTile()
            switch style {
            case .original: drawToolbox()
            case .clock: drawClock(reading)
            case .binaryClock: drawBinary(reading)
            }
            return true
        }
    }
    private static func gradient(_ top: NSColor, _ bottom: NSColor, in path: NSBezierPath) {
        NSGradient(starting: bottom, ending: top)?.draw(in: path, angle: 90)
    }
    private static func rounded(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }
    private static func drawTile() {
        let tile = rounded(NSRect(x: 60, y: 60, width: 904, height: 904), radius: 205)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 22; shadow.shadowOffset = NSSize(width: 0, height: -9); shadow.set()
        ink.setFill(); tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        gradient(NSColor(srgbRed: 0.13, green: 0.23, blue: 0.30, alpha: 1), ink, in: tile)
        NSGraphicsContext.saveGraphicsState()
        tile.addClip()
        NSGradient(starting: cyan.withAlphaComponent(0.13), ending: cyan.withAlphaComponent(0))?
            .draw(in: NSBezierPath(ovalIn: NSRect(x: 130, y: 460, width: 764, height: 650)), relativeCenterPosition: NSPoint(x: 0, y: 0))
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.10).setStroke(); tile.lineWidth = 2; tile.stroke()
    }
    private static func drawToolbox() {
        let handle = rounded(NSRect(x: 367, y: 578, width: 290, height: 212), radius: 58)
        handle.append(rounded(NSRect(x: 420, y: 607, width: 184, height: 128), radius: 23))
        handle.windingRule = .evenOdd
        gradient(NSColor(srgbRed: 0.95, green: 0.98, blue: 1, alpha: 1), NSColor(srgbRed: 0.65, green: 0.75, blue: 0.81, alpha: 1), in: handle)

        let body = rounded(NSRect(x: 230, y: 255, width: 564, height: 342), radius: 66)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
        shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width: 0, height: -15); shadow.set()
        NSColor.white.setFill(); body.fill()
        NSGraphicsContext.restoreGraphicsState()
        gradient(NSColor(srgbRed: 0.95, green: 0.98, blue: 1, alpha: 1), NSColor(srgbRed: 0.74, green: 0.82, blue: 0.87, alpha: 1), in: body)
        let lid = rounded(NSRect(x: 230, y: 483, width: 564, height: 145), radius: 49)
        gradient(.white, NSColor(srgbRed: 0.85, green: 0.91, blue: 0.94, alpha: 1), in: lid)
        let seam = NSBezierPath(); seam.move(to: NSPoint(x: 244, y: 483)); seam.line(to: NSPoint(x: 780, y: 483))
        ink.withAlphaComponent(0.25).setStroke(); seam.lineWidth = 5; seam.stroke()
        let latch = rounded(NSRect(x: 468, y: 425, width: 88, height: 132), radius: 23)
        gradient(cyan, NSColor(srgbRed: 0.05, green: 0.61, blue: 0.72, alpha: 1), in: latch)
        let slot = rounded(NSRect(x: 495, y: 469, width: 34, height: 36), radius: 10)
        ink.withAlphaComponent(0.75).setFill(); slot.fill()
    }
    private static func drawClock(_ reading: BinaryClockReading) {
        let face = NSBezierPath(ovalIn: NSRect(x: 204, y: 204, width: 616, height: 616))
        gradient(.white, NSColor(srgbRed: 0.80, green: 0.88, blue: 0.92, alpha: 1), in: face)
        ink.withAlphaComponent(0.45).setStroke()
        for index in 0..<12 {
            let angle = Double(index) * .pi / 6
            let tick = NSBezierPath(); tick.lineWidth = index % 3 == 0 ? 15 : 8; tick.lineCapStyle = .round
            tick.move(to: point(angle, index % 3 == 0 ? 246 : 262)); tick.line(to: point(angle, 276)); tick.stroke()
        }
        ink.setStroke()
        hand(.pi / 2 - (Double(reading.hour % 12) + Double(reading.minute) / 60) * .pi / 6, length: 148, width: 34)
        NSColor(srgbRed: 0.02, green: 0.56, blue: 0.65, alpha: 1).setStroke()
        hand(.pi / 2 - Double(reading.minute) * .pi / 30, length: 224, width: 25)
        ink.setFill(); NSBezierPath(ovalIn: NSRect(x: 488, y: 488, width: 48, height: 48)).fill()
    }
    private static func drawBinary(_ reading: BinaryClockReading) {
        for (column, digit) in reading.digits.enumerated() {
            for (row, weight) in BinaryClockReading.weights.enumerated() {
                let lit = BinaryClockReading.isLit(digit, weight: weight)
                let cell = rounded(NSRect(x: 178 + column * 108 + (column / 2) * 20, y: 678 - row * 141, width: 88, height: 96), radius: 21)
                if lit {
                    gradient(NSColor(srgbRed: 0.72, green: 1, blue: 0.98, alpha: 1), cyan, in: cell)
                } else {
                    NSColor.white.withAlphaComponent(0.07).setFill(); cell.fill()
                    NSColor.white.withAlphaComponent(0.14).setStroke(); cell.lineWidth = 3; cell.stroke()
                }
            }
        }
    }
    private static func point(_ angle: Double, _ radius: Double) -> NSPoint {
        NSPoint(x: 512 + cos(angle) * radius, y: 512 + sin(angle) * radius)
    }
    private static func hand(_ angle: Double, length: Double, width: CGFloat) {
        let path = NSBezierPath(); path.lineWidth = width; path.lineCapStyle = .round
        path.move(to: NSPoint(x: 512, y: 512)); path.line(to: point(angle, length)); path.stroke()
    }
}
