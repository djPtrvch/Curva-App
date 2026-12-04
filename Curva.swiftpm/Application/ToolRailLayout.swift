import SwiftUI

/// Fill the first column from top to bottom before wrapping to the next.
struct ToolRailLayout: Layout {
    let columns: Int
    private let gap: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = max(1, (subviews.count + columns - 1) / columns)
        if columns == 1 {
            let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: 52, height: nil)).height }
            return CGSize(width: 52, height: heights.reduce(0, +) + gap * CGFloat(max(0, heights.count - 1)))
        }
        return CGSize(width: CGFloat(columns) * 56 - gap, height: CGFloat(rows) * 50 - gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = max(1, (subviews.count + columns - 1) / columns)
        var y = bounds.minY
        for (index, view) in subviews.enumerated() {
            let column = index / rows
            let row = index % rows
            let top = columns == 1 ? y : bounds.minY + CGFloat(row) * 50
            let size = ProposedViewSize(width: 52, height: nil)
            view.place(at: CGPoint(x: bounds.minX + CGFloat(column) * 56 + 26, y: top), anchor: .top, proposal: size)
            if columns == 1 { y += view.sizeThatFits(size).height + gap }
        }
    }
}
