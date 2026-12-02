import CoreGraphics

struct PathWarp {
    private static let accuracy: CGFloat = 0.25
    private let source: CanvasObject
    private let frame: CGRect
    private(set) var corners: [CGPoint]

    init?(object: CanvasObject) {
        guard let source = object.vectorPath == nil ? object.convertedToPath() : object,
              source.vectorPath != nil else { return nil }
        let bounds = source.localPath.boundingBoxOfPath
        guard !bounds.isNull, !bounds.isInfinite else { return nil }
        let width = max(12, bounds.width)
        let height = max(12, bounds.height)
        let frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        self.source = source
        self.frame = frame
        corners = [
            CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
            CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)
        ]
    }

    var documentCorners: [CGPoint] { corners.map { $0.applying(source.documentTransform) } }

    func target(at point: CGPoint, scale: CGFloat) -> Int? {
        let points = documentCorners
        let distances = points.map { hypot($0.x - point.x, $0.y - point.y) }
        guard let index = distances.indices.min(by: { distances[$0] < distances[$1] }),
              distances[index] * scale <= 22 else { return nil }
        return index
    }

    func moving(_ index: Int, by documentDelta: CGPoint) -> Self? {
        guard corners.indices.contains(index), documentDelta.x.isFinite, documentDelta.y.isFinite else { return nil }
        let inverse = source.documentTransform.inverted()
        let start = CGPoint.zero.applying(inverse)
        let tip = documentDelta.applying(inverse)
        var moved = self
        moved.corners[index] = Self.add(corners[index], Self.subtract(tip, start))
        return moved.isConvex ? moved : nil
    }

    private var isConvex: Bool {
        for index in corners.indices {
            let a = corners[index]
            let b = corners[(index + 1) % 4]
            let c = corners[(index + 2) % 4]
            let first = Self.subtract(b, a)
            let second = Self.subtract(c, b)
            let area = first.x * second.y - first.y * second.x
            if !area.isFinite || area <= frame.width * frame.height * 0.001 { return false }
        }
        return true
    }

    func object() -> CanvasObject? {
        guard let path = source.vectorPath else { return nil }
        let result = CGMutablePath()
        var budget = VectorPath.maximumNodes
        for contour in path.contours {
            let nodes = contour.map { node in
                node.mapping { VectorPath.position($0, in: source.localFrame) }
            }
            guard let first = nodes.first else { return nil }
            result.move(to: mapped(normalized(first.anchor.cgPoint)))
            let count = path.closed ? nodes.count : nodes.count - 1
            if !path.closed { budget -= 1 }
            for index in 0..<count {
                let from = nodes[index]
                let to = nodes[(index + 1) % nodes.count]
                let start = from.anchor.cgPoint
                let end = to.anchor.cgPoint
                let curved = from.outgoing != nil || to.incoming != nil
                let first = curved ? from.outgoing?.cgPoint ?? start : Self.interpolate(start, end, at: 1.0 / 3.0)
                let second = curved ? to.incoming?.cgPoint ?? end : Self.interpolate(start, end, at: 2.0 / 3.0)
                let points = [start, first, second, end].map { normalized($0) }
                guard append(points, to: result, budget: &budget) else { return nil }
            }
            if path.closed { result.closeSubpath() }
        }

        guard let contours = VectorPath.readContours(result), contours.count == path.contours.count,
              contours.allSatisfy({ $0.closed == path.closed }) else { return nil }
        let nodes = contours.map(\.nodes)
        let style = source.style ?? .fallback(for: source)
        if style.mask != nil || [.linear, .radial, .angular].contains(style.fill) {
            return source.replacingGeometry(with: VectorPath.normalized(nodes, closed: path.closed, in: source.localFrame))
        }
        guard let fitted = VectorPath.fit(contours: nodes, closed: path.closed) else { return nil }
        var framed = source
        let center = CGPoint(x: fitted.frame.midX, y: fitted.frame.midY).applying(source.documentTransform)
        framed.width = Double(fitted.frame.width)
        framed.height = Double(fitted.frame.height)
        framed.x = Double(center.x) - framed.width / 2
        framed.y = Double(center.y) - framed.height / 2
        return framed.replacingGeometry(with: fitted.path)
    }

    private func append(
        _ points: [CGPoint], to path: CGMutablePath, budget: inout Int, depth: Int = 0
    ) -> Bool {
        guard budget > 0 else { return false }
        if approximationError(points) > Self.accuracy {
            guard depth < 16 else { return false }
            let a = Self.interpolate(points[0], points[1], at: 0.5)
            let b = Self.interpolate(points[1], points[2], at: 0.5)
            let c = Self.interpolate(points[2], points[3], at: 0.5)
            let d = Self.interpolate(a, b, at: 0.5)
            let e = Self.interpolate(b, c, at: 0.5)
            let middle = Self.interpolate(d, e, at: 0.5)
            guard append([points[0], a, d, middle], to: path, budget: &budget, depth: depth + 1) else { return false }
            return append([middle, e, c, points[3]], to: path, budget: &budget, depth: depth + 1)
        }

        let start = mapped(points[0])
        let end = mapped(points[3])
        let first = Self.add(start, derivative(at: points[0], along: Self.subtract(points[1], points[0])))
        let second = Self.add(end, derivative(at: points[3], along: Self.subtract(points[2], points[3])))
        let straightFirst = Self.subtract(first, Self.interpolate(start, end, at: 1.0 / 3.0))
        let straightSecond = Self.subtract(second, Self.interpolate(start, end, at: 2.0 / 3.0))
        if hypot(straightFirst.x, straightFirst.y) < 0.000001 && hypot(straightSecond.x, straightSecond.y) < 0.000001 {
            path.addLine(to: end)
        } else {
            path.addCurve(to: end, control1: first, control2: second)
        }
        budget -= 1
        return true
    }

    private var across: CGPoint { Self.subtract(corners[1], corners[0]) }
    private var down: CGPoint { Self.subtract(corners[3], corners[0]) }
    private var twist: CGPoint { Self.subtract(Self.subtract(corners[2], corners[3]), across) }

    private func normalized(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }

    private func mapped(_ p: CGPoint) -> CGPoint {
        Self.add(corners[0], Self.add(Self.scaled(across, by: p.x),
                                     Self.add(Self.scaled(down, by: p.y), Self.scaled(twist, by: p.x * p.y))))
    }

    private func derivative(at point: CGPoint, along direction: CGPoint) -> CGPoint {
        let crossTerm = point.x * direction.y + point.y * direction.x
        return Self.add(Self.scaled(across, by: direction.x),
                        Self.add(Self.scaled(down, by: direction.y), Self.scaled(twist, by: crossTerm)))
    }

    private func approximationError(_ points: [CGPoint]) -> CGFloat {
        // Only the bilinear product differs from the endpoint-tangent cubic.
        // Compare its degree-six Bézier coefficients with the degree-elevated approximation.
        let u = points.map(\.x)
        let v = points.map(\.y)
        let firstProduct = u[0] * v[0]
        let lastProduct = u[3] * v[3]
        let cubic = [
            firstProduct, firstProduct + u[0] * (v[1] - v[0]) + v[0] * (u[1] - u[0]),
            lastProduct + u[3] * (v[2] - v[3]) + v[3] * (u[2] - u[3]), lastProduct
        ]
        let chooseThree: [CGFloat] = [1, 3, 3, 1]
        let chooseSix: [CGFloat] = [1, 6, 15, 20, 15, 6, 1]
        var error: CGFloat = 0
        for degree in 2...4 {
            var coefficient: CGFloat = 0
            for i in max(0, degree - 3)...min(3, degree) {
                let j = degree - i
                coefficient += chooseThree[i] * chooseThree[j] * (u[i] * v[j] - cubic[i])
            }
            error = max(error, abs(coefficient) / chooseSix[degree])
        }
        let cross = twist
        return error * hypot(cross.x, cross.y)
    }

    private static func interpolate(_ a: CGPoint, _ b: CGPoint, at t: CGFloat) -> CGPoint {
        add(a, scaled(subtract(b, a), by: t))
    }

    private static func scaled(_ a: CGPoint, by factor: CGFloat) -> CGPoint {
        CGPoint(x: a.x * factor, y: a.y * factor)
    }

    private static func add(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    private static func subtract(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
}
