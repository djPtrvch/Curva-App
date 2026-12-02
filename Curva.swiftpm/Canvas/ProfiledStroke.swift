import CoreGraphics

enum ProfiledStroke {
    static func outline(for path: CGPath, stroke: ShapeStroke) -> CGPath? {
        guard stroke.needsOutline, stroke.width > 0 else { return nil }

        let points = sample(path, tolerance: max(0.25, CGFloat(stroke.width) / 32))
        let lengths = zip(points, points.dropFirst()).map { magnitude(vector(from: $0.0, to: $0.1)) }
        let length = lengths.reduce(0, +)
        guard length > 0 else { return nil }

        let profile = stroke.profile ?? .uniform
        let radius = CGFloat(stroke.width) / 2
        let radii = sections(points, lengths: lengths, total: length, radius: radius, profile: profile)
        let outline = CGMutablePath()
        let sides = zip(radii, radii.dropFirst()).map { pair -> CGPoint in
            let direction = vector(from: pair.0.point, to: pair.1.point)
            let length = magnitude(direction)
            return CGPoint(x: -direction.y / length, y: direction.x / length)
        }
        for index in sides.indices {
            let from = radii[index]
            let to = radii[index + 1]
            let side = sides[index]
            polygon([offset(from.point, by: side, amount: from.radius),
                     offset(from.point, by: side, amount: -from.radius),
                     offset(to.point, by: side, amount: -to.radius),
                     offset(to.point, by: side, amount: to.radius)], in: outline)
        }
        for index in 1..<sides.count {
            join(radii[index], from: sides[index - 1], to: sides[index],
                 style: stroke.join ?? .round, in: outline)
        }
        if let first = radii.first, let last = radii.last, let firstSide = sides.first, let lastSide = sides.last {
            cap(first, normal: firstSide, direction: -1, style: stroke.startCap, in: outline)
            cap(last, normal: lastSide, direction: 1, style: stroke.endCap, in: outline)
        }
        return outline
    }

    private struct Section {
        let point: CGPoint
        let radius: CGFloat
    }

    private static func sections(
        _ points: [CGPoint], lengths: [CGFloat], total: CGFloat, radius: CGFloat, profile: BrushProfile
    ) -> [Section] {
        if profile == .calligraphy {
            let nibAngle = CGFloat.pi / 6
            return points.indices.map { index in
                let before = points[max(0, index - 1)]
                let after = points[min(points.count - 1, index + 1)]
                let direction = vector(from: before, to: after)
                let angle = atan2(direction.y, direction.x)
                let width = 0.18 + 0.82 * abs(sin(angle - nibAngle))
                return Section(point: points[index], radius: radius * width)
            }
        }

        func width(at position: CGFloat) -> CGFloat {
            let progress = min(1, max(0, position / total))
            switch profile {
            case .uniform, .calligraphy:
                return radius
            case .wedge:
                return radius * (0.18 + 0.82 * progress)
            case .tapered:
                let rise = min(1, min(progress, 1 - progress) / 0.22)
                return radius * (0.18 + 0.82 * rise)
            }
        }

        let transitions: [CGFloat] = profile == .tapered ? [total * 0.22, total * 0.78] : []
        var position: CGFloat = 0
        var result = [Section(point: points[0], radius: width(at: 0))]
        for (index, length) in lengths.enumerated() {
            let next = position + length
            let direction = vector(from: points[index], to: points[index + 1])
            for transition in transitions where transition > position && transition < next {
                let point = offset(points[index], by: direction, amount: (transition - position) / length)
                if point != result.last?.point && point != points[index + 1] {
                    result.append(Section(point: point, radius: width(at: transition)))
                }
            }
            result.append(Section(point: points[index + 1], radius: width(at: next)))
            position = next
        }
        return result
    }

    private static func join(
        _ section: Section, from first: CGPoint, to second: CGPoint, style: StrokeJoin, in path: CGMutablePath
    ) {
        let turn = first.x * second.y - first.y * second.x
        let cosine = first.x * second.x + first.y * second.y
        guard abs(turn) > 0.0001 || cosine < 0 else { return }
        if style == .round {
            disk(section, in: path)
            return
        }

        let sign: CGFloat = turn > 0 ? -1 : 1
        let width = section.radius * sign
        let a = offset(section.point, by: first, amount: width)
        let b = offset(section.point, by: second, amount: width)
        let denominator = 1 + cosine
        if style == .miter, denominator > 0, sqrt(2 / denominator) <= ShapeStroke.miterLimit {
            let bisector = CGPoint(x: first.x + second.x, y: first.y + second.y)
            let tip = offset(section.point, by: bisector, amount: width / denominator)
            polygon([section.point, a, tip, b], in: path)
        } else {
            polygon([section.point, a, b], in: path)
        }
    }

    private static func cap(
        _ section: Section, normal: CGPoint, direction: CGFloat, style: StrokeCap, in path: CGMutablePath
    ) {
        switch style {
        case .butt:
            break
        case .round:
            disk(section, in: path)
        case .square:
            let a = offset(section.point, by: normal, amount: section.radius)
            let b = offset(section.point, by: normal, amount: -section.radius)
            let tangent = CGPoint(x: normal.y, y: -normal.x)
            let extensionLength = section.radius * direction
            polygon([a, b, offset(b, by: tangent, amount: extensionLength),
                     offset(a, by: tangent, amount: extensionLength)], in: path)
        }
    }

    private static func disk(_ section: Section, in path: CGMutablePath) {
        let points = (0..<16).map { index in
            let angle = CGFloat(index) * .pi / 8
            return offset(section.point, by: CGPoint(x: cos(angle), y: sin(angle)), amount: section.radius)
        }
        polygon(points, in: path)
    }

    private static func polygon(_ points: [CGPoint], in path: CGMutablePath) {
        let start = points[0]
        let edges = points.dropFirst().map { vector(from: start, to: $0) }
        let area = zip(edges, edges.dropFirst()).reduce(CGFloat.zero) {
            $0 + $1.0.x * $1.1.y - $1.0.y * $1.1.x
        }
        guard area != 0 else { return }
        // Keep overlapping pieces in the same winding direction.
        path.addLines(between: area > 0 ? points : Array(points.reversed()))
        path.closeSubpath()
    }

    private static func sample(_ path: CGPath, tolerance: CGFloat) -> [CGPoint] {
        var points: [CGPoint] = []
        func append(_ point: CGPoint) {
            if points.last != point { points.append(point) }
        }
        func addCurve(_ start: CGPoint, _ a: CGPoint, _ b: CGPoint, _ end: CGPoint) {
            let polygonLength = magnitude(vector(from: start, to: a)) + magnitude(vector(from: a, to: b))
                + magnitude(vector(from: b, to: end))
            let chord = magnitude(vector(from: start, to: end))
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
        path.applyWithBlock { pointer in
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

    private static func vector(from start: CGPoint, to end: CGPoint) -> CGPoint {
        CGPoint(x: end.x - start.x, y: end.y - start.y)
    }

    private static func magnitude(_ vector: CGPoint) -> CGFloat {
        hypot(vector.x, vector.y)
    }

    private static func offset(_ point: CGPoint, by vector: CGPoint, amount: CGFloat) -> CGPoint {
        CGPoint(x: point.x + vector.x * amount, y: point.y + vector.y * amount)
    }
}
