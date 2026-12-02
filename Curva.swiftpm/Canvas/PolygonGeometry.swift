import CoreGraphics
import Foundation

extension PolygonSettings {
    func path(in frame: CGRect) -> CGPath {
        guard isValid else { return CGPath(rect: frame, transform: nil) }
        if sides == 4 && individualRadii == nil {
            let radius = min(CGFloat(cornerRadius), min(frame.width, frame.height) / 2)
            if radius == 0 { return CGPath(rect: frame, transform: nil) }
            return CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }

        let points = fittedVertices(in: frame)
        let path = CGMutablePath()
        let radii = limitedRadii(for: points)
        if radii.allSatisfy({ $0 == 0 }) {
            path.addLines(between: points)
        } else {
            path.move(to: midpoint(points[sides - 1], points[0]))
            for index in points.indices {
                let corner = points[index]
                let edgeMidpoint = midpoint(corner, points[(index + 1) % sides])
                if radii[index] == 0 {
                    path.addLine(to: corner)
                } else {
                    path.addArc(tangent1End: corner, tangent2End: edgeMidpoint, radius: radii[index])
                }
                path.addLine(to: edgeMidpoint)
            }
        }
        path.closeSubpath()
        return path
    }

    func fittedVertices(in frame: CGRect) -> [CGPoint] {
        if sides == 4 {
            return [
                CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)
            ]
        }
        let turn = 2 * CGFloat.pi / CGFloat(sides)
        let unit = (0..<sides).map { index in
            let angle = CGFloat(index) * turn - CGFloat.pi / 2
            return CGPoint(x: cos(angle), y: sin(angle))
        }
        let x = unit.map(\.x)
        let y = unit.map(\.y)
        let minX = x.min() ?? -1
        let minY = y.min() ?? -1
        let scaleX = frame.width / ((x.max() ?? 1) - minX)
        let scaleY = frame.height / ((y.max() ?? 1) - minY)
        return unit.map { vertex in
            CGPoint(x: frame.minX + (vertex.x - minX) * scaleX,
                    y: frame.minY + (vertex.y - minY) * scaleY)
        }
    }

    private func limitedRadii(for points: [CGPoint]) -> [CGFloat] {
        let requested = (individualRadii ?? Array(repeating: cornerRadius, count: sides)).map { CGFloat($0) }
        guard requested.contains(where: { $0 > 0 }) else { return requested }

        let limit = cornerRadiusLimit(for: points)
        return requested.map { min($0, limit) }
    }

    // Use the same geometric limit for the path and its on-canvas handles.
    func cornerRadiusLimit(for points: [CGPoint]) -> CGFloat {
        let limits = points.indices.map { index -> CGFloat in
            let corner = points[index]
            let previous = points[(index + sides - 1) % sides]
            let next = points[(index + 1) % sides]
            let a = CGPoint(x: previous.x - corner.x, y: previous.y - corner.y)
            let b = CGPoint(x: next.x - corner.x, y: next.y - corner.y)
            let aLength = hypot(a.x, a.y)
            let bLength = hypot(b.x, b.y)
            let dot = a.x * b.x + a.y * b.y
            let cross = abs(a.x * b.y - a.y * b.x)
            let denominator = aLength * bLength + dot
            if denominator > 0 {
                let halfEdge = min(aLength, bLength) / 2
                let limit = halfEdge * (cross / denominator)
                return limit
            }
            return CGFloat.infinity
        }
        let maximum = CGFloat(CornerRadii.radiusRange.upperBound)
        return min(maximum, limits.min() ?? 0)
    }

    private func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }
}
