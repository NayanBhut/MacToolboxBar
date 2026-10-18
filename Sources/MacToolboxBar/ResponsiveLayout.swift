import SwiftUI

/// Wrap controls at their natural widths instead of compressing button labels.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    struct Arrangement {
        let positions: [CGPoint]
        let sizes: [CGSize]
        let size: CGSize
    }

    static func arrange(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> Arrangement {
        let width = max(1, width)
        var positions: [CGPoint] = []
        var placedSizes: [CGSize] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for original in sizes {
            let size = CGSize(width: min(original.width, width), height: original.height)
            if x > 0 && x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            placedSizes.append(size)
            usedWidth = max(usedWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return Arrangement(positions: positions, sizes: placedSizes, size: CGSize(width: usedWidth, height: sizes.isEmpty ? 0 : y + rowHeight))
    }

    private func arrangement(proposal: ProposedViewSize, subviews: Subviews) -> Arrangement {
        let idealSizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let idealWidth = idealSizes.reduce(0) { $0 + $1.width } + CGFloat(max(0, idealSizes.count - 1)) * spacing
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? max(1, idealWidth)
        // Measure oversized controls again at their available width so wrapping text gets its full height.
        let sizes = zip(subviews, idealSizes).map { view, size in
            size.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : size
        }
        return Self.arrange(sizes, width: width, spacing: spacing)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangement(proposal: ProposedViewSize(width: bounds.width, height: nil), subviews: subviews)
        for index in subviews.indices {
            subviews[index].place(at: CGPoint(x: bounds.minX + result.positions[index].x, y: bounds.minY + result.positions[index].y),
                                  anchor: .topLeading, proposal: ProposedViewSize(result.sizes[index]))
        }
    }
}

@MainActor
enum ModuleCardLayout {
    static let minimumCompactWidth: CGFloat = 360
    static func rows(_ modules: [any Module], availableWidth: CGFloat) -> [CardRow] {
        let canPair = availableWidth >= minimumCompactWidth * 2 + 10
        var rows: [CardRow] = []
        var index = 0
        while index < modules.count {
            let module = modules[index]
            if canPair, module.prefersHalfWidth, index + 1 < modules.count, modules[index + 1].prefersHalfWidth {
                rows.append(CardRow(id: module.id, modules: [module, modules[index + 1]], stretchesFull: true))
                index += 2
            } else {
                rows.append(CardRow(id: module.id, modules: [module], stretchesFull: true))
                index += 1
            }
        }
        return rows
    }
}
