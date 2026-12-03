import UIKit

@MainActor
enum CanvasRulers {
    static let band: CGFloat = 28

    static func tickStep(atScale scale: CGFloat) -> CGFloat {
        let gaps: [CGFloat] = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]
        let major = gaps.first { $0 * scale >= 56 } ?? 20_000
        return major / 5
    }

    static func bands(around page: CGRect) -> (top: CGRect, left: CGRect, corner: CGRect) {
        let top = CGRect(x: page.minX, y: page.minY - band, width: page.width, height: band)
        let left = CGRect(x: page.minX - band, y: page.minY, width: band, height: page.height)
        let corner = CGRect(x: left.minX, y: top.minY, width: band, height: band)
        return (top, left, corner)
    }

    static func draw(viewport: CanvasViewport, viewBounds: CGRect, page: CGRect, in context: CGContext) {
        let rulers = bands(around: viewport.viewRect(for: page))
        let top = rulers.top.intersection(viewBounds)
        let left = rulers.left.intersection(viewBounds)
        guard !top.isEmpty || !left.isEmpty else { return }
        let step = tickStep(atScale: viewport.scale)

        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(UIColor(white: 0.72, alpha: 1).cgColor)
        context.setLineWidth(1)
        let labels: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: UIColor(white: 0.9, alpha: 1)
        ]

        if !top.isEmpty {
            context.saveGState()
            context.clip(to: top)
            let first = viewport.documentPoint(at: top.origin).x
            let last = viewport.documentPoint(at: CGPoint(x: top.maxX, y: top.minY)).x
            let edge = rulers.top.maxY
            ticks(from: max(page.minX, first), through: min(page.maxX, last), step: step) { coordinate, isMajor in
                let x = viewport.viewPoint(at: CGPoint(x: coordinate, y: 0)).x
                context.move(to: CGPoint(x: x, y: edge))
                context.addLine(to: CGPoint(x: x, y: edge - (isMajor ? 13 : 7)))
                context.strokePath()
                if isMajor {
                    let label = String(Int(coordinate.rounded())) as NSString
                    let width = label.size(withAttributes: labels).width
                    if top.width >= width + 4 {
                        let labelX = max(top.minX + 2, min(x + 2, top.maxX - width - 2))
                        label.draw(at: CGPoint(x: labelX, y: edge - 27), withAttributes: labels)
                    }
                }
            }
            context.restoreGState()
        }

        if !left.isEmpty {
            context.saveGState()
            context.clip(to: left)
            let first = viewport.documentPoint(at: left.origin).y
            let last = viewport.documentPoint(at: CGPoint(x: left.minX, y: left.maxY)).y
            let edge = rulers.left.maxX
            ticks(from: max(page.minY, first), through: min(page.maxY, last), step: step) { coordinate, isMajor in
                let y = viewport.viewPoint(at: CGPoint(x: 0, y: coordinate)).y
                context.move(to: CGPoint(x: edge, y: y))
                context.addLine(to: CGPoint(x: edge - (isMajor ? 13 : 7), y: y))
                context.strokePath()
                if isMajor {
                    let label = String(Int(coordinate.rounded())) as NSString
                    let width = label.size(withAttributes: labels).width
                    if left.height >= width + 4 {
                        let labelY = max(left.minY + 2, min(y + 2, left.maxY - width - 2))
                        context.saveGState()
                        context.translateBy(x: edge - 15, y: labelY)
                        context.rotate(by: .pi / 2)
                        label.draw(at: .zero, withAttributes: labels)
                        context.restoreGState()
                    }
                }
            }
            context.restoreGState()
        }
    }

    private static func ticks(
        from lower: CGFloat, through upper: CGFloat, step: CGFloat, draw: (CGFloat, Bool) -> Void
    ) {
        guard lower <= upper else { return }
        let first = Int(ceil(lower / step))
        let last = Int(floor(upper / step))
        guard first <= last else { return }
        for tick in first...last { draw(CGFloat(tick) * step, tick.isMultiple(of: 5)) }
    }
}
