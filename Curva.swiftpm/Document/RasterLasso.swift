import CoreGraphics

struct RasterLasso: Codable, Equatable, Sendable {
    static let maximumPoints = 2_048
    var points: [PathPoint]

    var isValid: Bool {
        guard (3...Self.maximumPoints).contains(points.count), let first = points.first,
              points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return false }
        let area = zip(points.dropFirst(), points.dropFirst(2)).reduce(0.0) { total, pair in
            let a = pair.0
            let b = pair.1
            let clockwise = (a.x - first.x) * (b.y - first.y)
            let counterclockwise = (a.y - first.y) * (b.x - first.x)
            return total + abs(clockwise - counterclockwise)
        }
        return area > 0.00001
    }

    func path(in frame: CGRect, closed: Bool = true) -> CGPath {
        let path = CGMutablePath()
        for (index, point) in points.enumerated() {
            let location = CGPoint(x: frame.minX + CGFloat(point.x) * frame.width,
                                   y: frame.minY + CGFloat(point.y) * frame.height)
            if index == 0 { path.move(to: location) }
            else { path.addLine(to: location) }
        }
        if closed, points.count > 2 { path.closeSubpath() }
        return path
    }
}
