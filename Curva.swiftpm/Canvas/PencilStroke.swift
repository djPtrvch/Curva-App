import CoreGraphics

struct PencilStroke {
    private static let maximumSamples = 8_192
    private(set) var points: [CGPoint] = []
    private var sampleSpacing: CGFloat = 2

    mutating func record(_ point: CGPoint, scale: CGFloat, final: Bool = false) {
        guard point.x.isFinite, point.y.isFinite else { return }
        if let last = points.last {
            let distance = hypot(point.x - last.x, point.y - last.y)
            guard distance > 0, final || distance * scale >= sampleSpacing else { return }
        }
        if points.count == Self.maximumSamples {
            points = stride(from: 0, to: points.count, by: 2).map { points[$0] }
            sampleSpacing *= 2
        }
        points.append(point)
    }

    var preview: CGPath {
        let path = CGMutablePath()
        guard points.count >= 2 else { return path }
        path.addLines(between: points)
        return path
    }

    static func defaultStroke(at scale: CGFloat) -> ShapeStroke {
        let width = min(CGFloat(ShapeStroke.maximumDrawingWidth), max(1, 3 / scale))
        return ShapeStroke(color: .blue, width: Double(width))
    }

    func object(at scale: CGFloat, stroke: ShapeStroke? = nil) -> CanvasObject? {
        guard points.count >= 2, scale.isFinite, scale > 0 else { return nil }
        var tolerance: CGFloat = 1.5 / scale
        var anchors = Self.simplified(points, tolerance: tolerance)
        while anchors.count > VectorPath.maximumNodes {
            tolerance *= 2
            anchors = Self.simplified(points, tolerance: tolerance)
        }
        let nodes = anchors.indices.map { index in
            let anchor = anchors[index]
            guard index > 0, index + 1 < anchors.count else { return PathNode(anchor: anchor) }
            return Self.node(at: anchor, between: anchors[index - 1], and: anchors[index + 1])
        }
        guard var object = VectorPath.object(nodes: nodes, closed: false) else { return nil }
        var style = LayerStyle.fallback(for: object)
        style.stroke = stroke ?? Self.defaultStroke(at: scale)
        object.style = style
        return object.isValid ? object : nil
    }

    static func simplified(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        let last = points.count - 1
        var keep: Set<Int> = [0, last]
        var ranges = [0...last]
        while let range = ranges.popLast() {
            let startIndex = range.lowerBound
            let endIndex = range.upperBound
            guard endIndex - startIndex > 1 else { continue }
            let start = points[startIndex]
            let end = points[endIndex]
            var farthest: Int?
            var distance = tolerance
            for index in (startIndex + 1)..<endIndex {
                let separation = Self.distance(from: points[index], to: start, end: end)
                if separation > distance {
                    farthest = index
                    distance = separation
                }
            }
            if let farthest {
                keep.insert(farthest)
                ranges.append(startIndex...farthest)
                ranges.append(farthest...endIndex)
            }
        }
        return keep.sorted().map { points[$0] }
    }

    private static func distance(from point: CGPoint, to start: CGPoint, end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let projection = ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared
        let t = min(1, max(0, projection))
        return hypot(point.x - (start.x + dx * t), point.y - (start.y + dy * t))
    }

    private static func node(at anchor: CGPoint, between previous: CGPoint, and next: CGPoint) -> PathNode {
        let incoming = CGPoint(x: anchor.x - previous.x, y: anchor.y - previous.y)
        let outgoing = CGPoint(x: next.x - anchor.x, y: next.y - anchor.y)
        let before = hypot(incoming.x, incoming.y)
        let after = hypot(outgoing.x, outgoing.y)
        guard before > 0, after > 0 else { return PathNode(anchor: anchor) }
        let dot = incoming.x * outgoing.x + incoming.y * outgoing.y
        guard dot / (before * after) >= 0.65 else { return PathNode(anchor: anchor) }
        let dx = incoming.x + outgoing.x
        let dy = incoming.y + outgoing.y
        let length = hypot(dx, dy)
        let ratio = min(before, after) / (3 * length)
        return PathNode(anchor: anchor, tangent: CGPoint(x: dx * ratio, y: dy * ratio))
    }
}
