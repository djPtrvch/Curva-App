import CoreGraphics

struct TextCurve {
    private struct Sample {
        let point: CGPoint
        let distance: CGFloat
    }

    private let samples: [Sample]
    var length: CGFloat { samples.last?.distance ?? 0 }

    init(path: CGPath, reversed: Bool = false) {
        let points = path.sampledOpenContour(tolerance: 0.1)
        let ordered = reversed ? Array(points.reversed()) : points
        var samples: [Sample] = []
        var distance: CGFloat = 0
        for point in ordered {
            if let last = samples.last {
                let step = hypot(point.x - last.point.x, point.y - last.point.y)
                guard step > 0 else { continue }
                distance += step
            }
            samples.append(Sample(point: point, distance: distance))
        }
        self.samples = samples
    }

    func position(at distance: CGFloat) -> (point: CGPoint, angle: CGFloat)? {
        guard samples.count >= 2, (0...length).contains(distance) else { return nil }
        var lower = 0
        var upper = samples.count - 1
        while upper - lower > 1 {
            let mid = (lower + upper) / 2
            if samples[mid].distance < distance { lower = mid }
            else { upper = mid }
        }

        let start = samples[lower]
        let end = samples[upper]
        let fraction = (distance - start.distance) / (end.distance - start.distance)
        let dx = end.point.x - start.point.x
        let dy = end.point.y - start.point.y
        return (CGPoint(x: start.point.x + fraction * dx, y: start.point.y + fraction * dy),
                atan2(dy, dx))
    }
}
