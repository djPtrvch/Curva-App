import CoreGraphics

struct PathSegment {
    let start: CGPoint
    let firstControl: CGPoint?
    let secondControl: CGPoint?
    let end: CGPoint

    private var isCurve: Bool { firstControl != nil || secondControl != nil }

    func nearest(to point: CGPoint) -> (parameter: CGFloat, distance: CGFloat)? {
        if !isCurve {
            let dx = end.x - start.x
            let dy = end.y - start.y
            let lengthSquared = dx * dx + dy * dy
            guard lengthSquared > 0 else { return nil }
            let dot = (point.x - start.x) * dx + (point.y - start.y) * dy
            let parameter = min(1, max(0, dot / lengthSquared))
            let nearest = interpolate(start, end, at: parameter)
            return (parameter, hypot(nearest.x - point.x, nearest.y - point.y))
        }

        func distanceSquared(at t: CGFloat) -> CGFloat {
            let nearest = subdivision(at: t).anchor
            let dx = nearest.x - point.x
            let dy = nearest.y - point.y
            return dx * dx + dy * dy
        }
        let samples = 32
        var distance = distanceSquared(at: 0)
        var sample = 0
        for index in 1...samples {
            let candidate = distanceSquared(at: CGFloat(index) / CGFloat(samples))
            if candidate < distance {
                distance = candidate
                sample = index
            }
        }
        var lower = CGFloat(max(0, sample - 1)) / CGFloat(samples)
        var upper = CGFloat(min(samples, sample + 1)) / CGFloat(samples)
        for _ in 0..<18 {
            let step = (upper - lower) / 3
            if distanceSquared(at: lower + step) <= distanceSquared(at: upper - step) {
                upper -= step
            } else {
                lower += step
            }
        }
        let parameter = (lower + upper) / 2
        let refined = distanceSquared(at: parameter)
        if refined > distance { return (CGFloat(sample) / CGFloat(samples), sqrt(distance)) }
        return (parameter, sqrt(refined))
    }

    func insert(at t: CGFloat, between startNode: inout PathNode, and endNode: inout PathNode) -> PathNode {
        guard isCurve else { return PathNode(anchor: interpolate(start, end, at: t)) }
        let split = subdivision(at: t)
        startNode.outgoing = PathPoint(split.startControl)
        endNode.incoming = PathPoint(split.endControl)
        var node = PathNode(anchor: split.anchor)
        node.incoming = PathPoint(split.incoming)
        node.outgoing = PathPoint(split.outgoing)
        node.smooth = true
        return node
    }

    private func subdivision(at t: CGFloat) -> (
        startControl: CGPoint, incoming: CGPoint, anchor: CGPoint, outgoing: CGPoint, endControl: CGPoint
    ) {
        let control1 = firstControl ?? start
        let control2 = secondControl ?? end
        let first = interpolate(start, control1, at: t)
        let middle = interpolate(control1, control2, at: t)
        let last = interpolate(control2, end, at: t)
        let incoming = interpolate(first, middle, at: t)
        let outgoing = interpolate(middle, last, at: t)
        return (first, incoming, interpolate(incoming, outgoing, at: t), outgoing, last)
    }

    private func interpolate(_ start: CGPoint, _ end: CGPoint, at fraction: CGFloat) -> CGPoint {
        CGPoint(x: start.x + (end.x - start.x) * fraction,
                y: start.y + (end.y - start.y) * fraction)
    }
}

extension CGPath {
    func sampledOpenContour(tolerance: CGFloat) -> [CGPoint] {
        var points: [CGPoint] = []
        func append(_ point: CGPoint) {
            if points.last != point { points.append(point) }
        }
        func addCurve(_ start: CGPoint, _ a: CGPoint, _ b: CGPoint, _ end: CGPoint) {
            func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
                hypot(second.x - first.x, second.y - first.y)
            }
            let polygonLength = distance(start, a) + distance(a, b) + distance(b, end)
            let chord = distance(start, end)
            let detail = min(CGFloat(48), sqrt(max(0, polygonLength - chord) / tolerance) * 4)
            let steps = max(2, Int(ceil(detail)))
            for index in 1...steps {
                let t = CGFloat(index) / CGFloat(steps)
                let u = 1 - t
                let weights = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
                let x = start.x * weights.0 + a.x * weights.1 + b.x * weights.2 + end.x * weights.3
                let y = start.y * weights.0 + a.y * weights.1 + b.y * weights.2 + end.y * weights.3
                append(CGPoint(x: x, y: y))
            }
        }
        applyWithBlock { pointer in
            let element = pointer.pointee
            switch element.type {
            case .moveToPoint, .addLineToPoint:
                append(element.points[0])
            case .addCurveToPoint:
                if let start = points.last {
                    addCurve(start, element.points[0], element.points[1], element.points[2])
                }
            default:
                break
            }
        }
        return points
    }
}
