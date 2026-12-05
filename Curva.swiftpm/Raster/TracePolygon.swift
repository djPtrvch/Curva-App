import Foundation

enum TracePolygon {
    // Orthogonal least squares treats vertical and shallow diagonals identically.
    private struct Line {
        let center: CGPoint
        let dx: CGFloat
        let dy: CGFloat

        init(_ samples: [CGPoint]) {
            let count = CGFloat(samples.count)
            center = CGPoint(x: samples.reduce(0) { $0 + $1.x } / count,
                             y: samples.reduce(0) { $0 + $1.y } / count)
            var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
            for point in samples {
                let x = point.x - center.x, y = point.y - center.y
                xx += x*x
                yy += y*y
                xy += x*y
            }
            let angle = atan2(2*xy, xx-yy) / 2
            dx = cos(angle)
            dy = sin(angle)
        }

        func distance(_ point: CGPoint) -> CGFloat {
            abs((point.x-center.x)*dy - (point.y-center.y)*dx)
        }

        func intersection(with other: Line, near corner: CGPoint) -> CGPoint? {
            let cross = dx*other.dy - dy*other.dx
            guard abs(cross) > 0.02 else { return nil }
            let t = ((other.center.x-center.x)*other.dy - (other.center.y-center.y)*other.dx) / cross
            let point = CGPoint(x: center.x+t*dx, y: center.y+t*dy)
            return hypot(point.x-corner.x, point.y-corner.y) <= 2 ? point : nil
        }
    }

    static func anchors(_ points: [CGPoint]) -> [CGPoint] {
        let corners = Array(PencilStroke.simplified(points + [points[0]], tolerance: 1.35).dropLast())
        guard corners.count >= 3 else { return points }
        // Split the original boundary at the provisional corners, including the closing edge.
        var start = 0
        var sides: [[CGPoint]] = []
        for end in points.indices.dropFirst() {
            if sides.count + 1 < corners.count && points[end] == corners[sides.count+1] {
                sides.append(Array(points[start...end]))
                start = end
            }
        }
        sides.append(Array(points[start...]) + [points[0]])
        // Remove a spurious corner only if the entire pair fits inside a one-pixel strip.
        var i = 0
        var visited = 0
        while sides.count > 3 && visited < sides.count {
            let j = (i+1) % sides.count
            let joined = sides[i] + sides[j].dropFirst()
            let line = Line(joined)
            if joined.allSatisfy({ line.distance($0) <= 0.78 }) {
                sides[i] = joined
                sides.remove(at: j)
                i = j == 0 ? sides.count-1 : i
                visited = 0
            } else {
                i = j
                visited += 1
            }
        }
        // A sharp tip may terminate in one flat pixel between two long straight edges.
        for index in sides.indices.reversed() where sides.count > 3 {
            let cap = sides[index]
            let a = cap[0], b = cap[cap.count-1]
            guard hypot(a.x-b.x, a.y-b.y) <= 2 else { continue }
            let before = sides[(index+sides.count-1) % sides.count]
            let after = sides[(index+1) % sides.count]
            func extent(_ side: [CGPoint]) -> CGFloat {
                let first = side[0], last = side[side.count-1]
                return hypot(last.x-first.x, last.y-first.y)
            }
            guard extent(before) >= 8, extent(after) >= 8,
                  Line(before).intersection(with: Line(after), near: b) != nil else { continue }
            sides.remove(at: index)
        }
        let lines = sides.map(Line.init)
        return sides.indices.map { index in
            let previous = (index + sides.count - 1) % sides.count
            return lines[previous].intersection(with: lines[index], near: sides[index][0]) ?? sides[index][0]
        }
    }
}
