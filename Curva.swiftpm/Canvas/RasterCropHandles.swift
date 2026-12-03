import CoreGraphics
import Foundation

@MainActor
struct RasterCropHandles {
    enum Edge: Equatable {
        case left, right, top, bottom
    }

    enum Handle: Equatable {
        case edge(Edge)
        case corner(horizontal: Edge, vertical: Edge)
    }

    let object: CanvasObject
    let viewport: CanvasViewport

    private var corners: [(point: CGPoint, horizontal: Edge, vertical: Edge)] {
        let f = object.localFrame
        return [
            (CGPoint(x: f.minX, y: f.minY), .left, .top),
            (CGPoint(x: f.maxX, y: f.minY), .right, .top),
            (CGPoint(x: f.maxX, y: f.maxY), .right, .bottom),
            (CGPoint(x: f.minX, y: f.maxY), .left, .bottom)
        ]
    }

    func target(at point: CGPoint) -> Handle? {
        let local = viewport.documentPoint(at: point).applying(object.documentTransform.inverted())
        let frame = object.localFrame
        let hitWidth = min(22 / viewport.scale, frame.width * 0.28)
        let hitHeight = min(22 / viewport.scale, frame.height * 0.28)
        if let corner = corners.first(where: {
            abs(local.x - $0.point.x) <= hitWidth && abs(local.y - $0.point.y) <= hitHeight
        }) {
            return .corner(horizontal: corner.horizontal, vertical: corner.vertical)
        }

        let x = min(frame.maxX, max(frame.minX, local.x))
        let y = min(frame.maxY, max(frame.minY, local.y))
        let distances: [(Edge, CGFloat)] = [
            (.left, hypot(local.x - frame.minX, local.y - y)),
            (.right, hypot(local.x - frame.maxX, local.y - y)),
            (.top, hypot(local.x - x, local.y - frame.minY)),
            (.bottom, hypot(local.x - x, local.y - frame.maxY))
        ]
        guard let nearest = distances.min(by: { $0.1 < $1.1 }),
              nearest.1 * viewport.scale <= 20 else { return nil }
        return .edge(nearest.0)
    }

    func crop(moving handle: Handle, by delta: CGPoint) -> RasterCrop? {
        guard var crop = object.raster?.crop else { return nil }
        let transform = object.documentTransform
        let center = CGPoint.zero.applying(transform)
        let offset = CGPoint(x: center.x + delta.x / viewport.scale, y: center.y + delta.y / viewport.scale)
            .applying(transform.inverted())
        let full = sourceFrame(for: crop)
        let dx = Double(offset.x / full.width)
        let dy = Double(offset.y / full.height)

        func move(_ edge: Edge) {
            switch edge {
            case .left: crop.left = limit(crop.left + dx, opposite: crop.right, full: Double(full.width))
            case .right: crop.right = limit(crop.right - dx, opposite: crop.left, full: Double(full.width))
            case .top: crop.top = limit(crop.top + dy, opposite: crop.bottom, full: Double(full.height))
            case .bottom: crop.bottom = limit(crop.bottom - dy, opposite: crop.top, full: Double(full.height))
            }
        }
        switch handle {
        case .edge(let edge):
            move(edge)
        case .corner(let horizontal, let vertical):
            move(horizontal)
            move(vertical)
        }
        return crop.isValid ? crop : nil
    }

    func drawDiscardedArea(_ image: CGImage, in context: CGContext) {
        guard let reference = object.raster, reference.crop != RasterCrop() else { return }
        let source = sourceFrame(for: reference.crop)
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(object.documentTransform)
        context.addRects([source, object.localFrame])
        context.clip(using: .evenOdd)
        context.setAlpha(CGFloat(object.style?.opacity ?? 1) * 0.70)
        SceneRenderer.drawTopDown(image, in: source, target: context)
        context.setAlpha(1)
        context.setFillColor(CurvaTheme.graphite.withAlphaComponent(0.30).cgColor)
        context.fill(source)
    }

    func draw(in context: CGContext) {
        let frame = object.localFrame
        let points = corners.map { viewPoint($0.point) }
        let outline = CGMutablePath()
        outline.addLines(between: points)
        outline.closeSubpath()

        context.saveGState()
        defer { context.restoreGState() }
        context.setLineJoin(.miter)
        context.addPath(outline)
        context.setStrokeColor(CurvaTheme.graphite.cgColor)
        context.setLineWidth(3)
        context.strokePath()
        context.addPath(outline)
        context.setStrokeColor(CurvaTheme.selectionGray.cgColor)
        context.setLineWidth(1)
        context.strokePath()

        let gripLength = min(19, min(frame.width, frame.height) * viewport.scale * 0.25)
        let edges = points.indices.map { index in
            let a = points[index]
            let b = points[(index + 1) % points.count]
            let distance = hypot(b.x - a.x, b.y - a.y)
            return CGPoint(x: (b.x - a.x) / distance, y: (b.y - a.y) / distance)
        }

        let grips = CGMutablePath()
        for index in points.indices {
            let start = points[index]
            let end = points[(index + 1) % points.count]
            let forward = edges[index]
            let backward = edges[(index + points.count - 1) % points.count]

            grips.move(to: translated(start, along: backward, by: -gripLength))
            grips.addLine(to: start)
            grips.addLine(to: translated(start, along: forward, by: gripLength))

            let center = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            grips.move(to: translated(center, along: forward, by: -gripLength / 2))
            grips.addLine(to: translated(center, along: forward, by: gripLength / 2))
        }
        context.addPath(grips)
        context.setLineWidth(5)
        context.strokePath()
    }

    private func sourceFrame(for crop: RasterCrop) -> CGRect {
        let frame = object.localFrame
        let width = frame.width / CGFloat(1 - crop.left - crop.right)
        let height = frame.height / CGFloat(1 - crop.top - crop.bottom)
        return CGRect(x: frame.minX - width * CGFloat(crop.left),
                      y: frame.minY - height * CGFloat(crop.top), width: width, height: height)
    }

    private func viewPoint(_ local: CGPoint) -> CGPoint {
        viewport.viewPoint(at: local.applying(object.documentTransform))
    }

    private func translated(_ point: CGPoint, along direction: CGPoint, by length: CGFloat) -> CGPoint {
        CGPoint(x: point.x + direction.x * length, y: point.y + direction.y * length)
    }

    private func limit(_ value: Double, opposite: Double, full: Double) -> Double {
        // Leave at least one document unit and respect the document's maximum trim.
        let maximum = min(0.99 - opposite, 1 - opposite - 1.000_001 / full)
        return min(max(0, maximum), max(0, value))
    }
}
