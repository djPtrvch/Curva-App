import UIKit

enum CanvasAidOverlay {
    static func draw(
        _ aids: ArtboardAids, on page: CGRect, viewport: CanvasViewport, viewBounds: CGRect,
        in context: CGContext
    ) {
        let scale = viewport.scale
        let visible = CGRect(origin: viewport.documentPoint(at: viewBounds.origin),
                             size: CGSize(width: viewBounds.width / scale, height: viewBounds.height / scale))
            .intersection(page)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineWidth(1 / scale)
        if aids.showGrid {
            let spacing = CGFloat(aids.gridSpacing)
            let gap = spacing * max(1, ceil(8 / (spacing * scale)))
            context.setStrokeColor(UIColor.systemGray.withAlphaComponent(0.24).cgColor)
            var x = ceil(visible.minX / gap) * gap
            while x <= visible.maxX {
                vertical(x, in: visible, context: context)
                x += gap
            }
            var y = ceil(visible.minY / gap) * gap
            while y <= visible.maxY {
                horizontal(y, in: visible, context: context)
                y += gap
            }
            context.strokePath()
        }
        if aids.showGuides {
            context.setStrokeColor(CurvaTheme.red.cgColor)
            for guide in aids.guides {
                let position = CGFloat(guide.position)
                if guide.axis == .vertical {
                    vertical(position, in: visible, context: context)
                } else {
                    horizontal(position, in: visible, context: context)
                }
            }
            context.strokePath()
        }
    }

    static func drawSnap(
        _ snap: CanvasSnap.Result, on page: CGRect, viewport: CanvasViewport, viewBounds: CGRect,
        in context: CGContext
    ) {
        let visible = viewport.viewRect(for: page).intersection(viewBounds)
        guard !visible.isNull, !visible.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(CurvaTheme.orange.cgColor)
        if let match = snap.horizontal {
            context.setLineWidth(match.isArtboardEdge ? 2 : 1)
            context.setLineDash(phase: 0, lengths: match.isArtboardEdge ? [] : [5, 4])
            let x = viewport.viewPoint(at: CGPoint(x: match.line, y: 0)).x
            vertical(x, in: visible, context: context)
            context.strokePath()
        }
        if let match = snap.vertical {
            context.setLineWidth(match.isArtboardEdge ? 2 : 1)
            context.setLineDash(phase: 0, lengths: match.isArtboardEdge ? [] : [5, 4])
            let y = viewport.viewPoint(at: CGPoint(x: 0, y: match.line)).y
            horizontal(y, in: visible, context: context)
            context.strokePath()
        }
    }

    private static func vertical(_ x: CGFloat, in visible: CGRect, context: CGContext) {
        guard x >= visible.minX, x <= visible.maxX else { return }
        context.move(to: CGPoint(x: x, y: visible.minY))
        context.addLine(to: CGPoint(x: x, y: visible.maxY))
    }

    private static func horizontal(_ y: CGFloat, in visible: CGRect, context: CGContext) {
        guard y >= visible.minY, y <= visible.maxY else { return }
        context.move(to: CGPoint(x: visible.minX, y: y))
        context.addLine(to: CGPoint(x: visible.maxX, y: y))
    }
}
