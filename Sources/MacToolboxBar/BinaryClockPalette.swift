// Palette values adapted from Desktop Binary Clock (MIT); see ThirdPartyNotices.
import AppKit
import SwiftUI

enum BinaryClockPalette {
    static let names = ["Text", "Rosewater", "Flamingo", "Pink", "Mauve", "Red", "Maroon", "Peach", "Yellow", "Green", "Teal", "Sky", "Sapphire", "Blue", "Lavender"]
    static func color(_ name: String) -> Color {
        switch name {
        case "Text": return adaptive(0.298, 0.310, 0.412, 0.804, 0.839, 0.957)
        case "Rosewater": return adaptive(0.863, 0.541, 0.471, 0.961, 0.878, 0.863)
        case "Flamingo": return adaptive(0.867, 0.471, 0.471, 0.949, 0.804, 0.804)
        case "Pink": return adaptive(0.918, 0.463, 0.796, 0.961, 0.761, 0.906)
        case "Mauve": return adaptive(0.533, 0.224, 0.937, 0.796, 0.651, 0.969)
        case "Red": return adaptive(0.824, 0.059, 0.224, 0.953, 0.545, 0.659)
        case "Maroon": return adaptive(0.902, 0.271, 0.325, 0.922, 0.627, 0.675)
        case "Peach": return adaptive(0.996, 0.392, 0.043, 0.980, 0.702, 0.529)
        case "Yellow": return adaptive(0.875, 0.557, 0.114, 0.976, 0.886, 0.686)
        case "Green": return adaptive(0.251, 0.627, 0.169, 0.651, 0.890, 0.631)
        case "Teal": return adaptive(0.090, 0.573, 0.600, 0.580, 0.886, 0.835)
        case "Sky": return adaptive(0.016, 0.647, 0.898, 0.537, 0.863, 0.922)
        case "Sapphire": return adaptive(0.125, 0.624, 0.710, 0.455, 0.780, 0.925)
        case "Blue": return adaptive(0.118, 0.400, 0.961, 0.537, 0.706, 0.980)
        case "Lavender": return adaptive(0.447, 0.529, 0.992, 0.706, 0.745, 0.996)
        default: return .primary
        }
    }
    private static func adaptive(_ lr: Double, _ lg: Double, _ lb: Double, _ dr: Double, _ dg: Double, _ db: Double) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(srgbRed: dark ? dr : lr, green: dark ? dg : lg, blue: dark ? db : lb, alpha: 1)
        })
    }
}
