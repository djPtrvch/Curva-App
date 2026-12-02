import CoreGraphics

struct PathPoint: Codable, Equatable, Sendable {
    let x: Double
    let y: Double

    init(_ point: CGPoint) {
        x = Double(point.x)
        y = Double(point.y)
    }

    var cgPoint: CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
    var isValid: Bool { x.isFinite && y.isFinite && abs(x) <= 1_000_000 && abs(y) <= 1_000_000 }
}

struct PathNode: Codable, Equatable, Sendable {
    var anchor: PathPoint
    var incoming: PathPoint?
    var outgoing: PathPoint?
    var smooth: Bool?

    init(anchor: CGPoint, tangent: CGPoint = .zero) {
        self.anchor = PathPoint(anchor)
        if tangent != .zero {
            smooth = true
            incoming = PathPoint(CGPoint(x: anchor.x - tangent.x, y: anchor.y - tangent.y))
            outgoing = PathPoint(CGPoint(x: anchor.x + tangent.x, y: anchor.y + tangent.y))
        }
    }

    func mapping(_ transform: (CGPoint) -> CGPoint) -> Self {
        var node = self
        node.anchor = PathPoint(transform(anchor.cgPoint))
        node.incoming = incoming.map { PathPoint(transform($0.cgPoint)) }
        node.outgoing = outgoing.map { PathPoint(transform($0.cgPoint)) }
        return node
    }

    var points: [PathPoint] { [anchor, incoming, outgoing].compactMap { $0 } }
}

struct VectorPath: Codable, Equatable, Sendable {
    static let maximumNodes = 4096
    var nodes: [PathNode]
    let closed: Bool
    var extraContours: [[PathNode]]?

    var contours: [[PathNode]] { [nodes] + (extraContours ?? []) }
    var allNodes: [PathNode] { contours.flatMap { $0 } }
    var nodeCount: Int { contours.reduce(0) { $0 + $1.count } }

    var isValid: Bool {
        let minimum = closed ? 3 : 2
        return nodeCount <= Self.maximumNodes && (closed || extraContours == nil)
            && contours.allSatisfy { contour in
                contour.count >= minimum && contour.allSatisfy { $0.points.allSatisfy(\.isValid) }
            }
    }

    init(nodes: [PathNode], closed: Bool) {
        self.nodes = nodes
        self.closed = closed
    }

    init(contours: [[PathNode]], closed: Bool) {
        self.init(nodes: contours.first ?? [], closed: closed)
        extraContours = contours.count > 1 ? Array(contours.dropFirst()) : nil
    }

    func nodeLocation(_ index: Int) -> (contour: Int, index: Int)? {
        guard index >= 0 else { return nil }
        var remaining = index
        for (index, contour) in contours.enumerated() {
            if remaining < contour.count { return (index, remaining) }
            remaining -= contour.count
        }
        return nil
    }

    func canDeleteNode(_ index: Int) -> Bool {
        guard let location = nodeLocation(index) else { return false }
        return contours[location.contour].count > (closed ? 3 : 2)
    }

    func path(in frame: CGRect) -> CGPath {
        if extraContours == nil {
            return Self.makePath(nodes.map { $0.mapping { Self.position($0, in: frame) } }, closed: closed)
        }
        let path = CGMutablePath()
        for contour in contours {
            let fitted = contour.map { $0.mapping { Self.position($0, in: frame) } }
            path.addPath(Self.makePath(fitted, closed: true))
        }
        return path
    }

    static func position(_ point: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
    }

    static func makePath(_ nodes: [PathNode], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard let first = nodes.first else { return path }
        path.move(to: first.anchor.cgPoint)
        func addSegment(from start: PathNode, to end: PathNode) {
            if start.outgoing != nil || end.incoming != nil {
                path.addCurve(to: end.anchor.cgPoint,
                              control1: (start.outgoing ?? start.anchor).cgPoint,
                              control2: (end.incoming ?? end.anchor).cgPoint)
            } else {
                path.addLine(to: end.anchor.cgPoint)
            }
        }
        for (start, end) in zip(nodes, nodes.dropFirst()) { addSegment(from: start, to: end) }
        if closed, let last = nodes.last {
            addSegment(from: last, to: first)
            path.closeSubpath()
        }
        return path
    }

    static func fit(_ nodes: [PathNode], closed: Bool) -> (path: Self, frame: CGRect)? {
        fit(contours: [nodes], closed: closed)
    }

    static func fit(contours: [[PathNode]], closed: Bool) -> (path: Self, frame: CGRect)? {
        let raw = Self(contours: contours, closed: closed)
        guard raw.isValid else { return nil }
        let points = raw.allNodes.flatMap(\.points).map(\.cgPoint)
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(),
              let top = points.map(\.y).min(), let bottom = points.map(\.y).max(),
              left != right || top != bottom else { return nil }
        let width = max(1, right - left)
        let height = max(1, bottom - top)
        let frame = CGRect(x: left + (right - left - width) / 2,
                           y: top + (bottom - top - height) / 2, width: width, height: height)
        return (normalized(contours, closed: closed, in: frame), frame)
    }

    static func normalized(_ contours: [[PathNode]], closed: Bool, in frame: CGRect) -> Self {
        let normalized = contours.map { contour in
            contour.map {
                $0.mapping { CGPoint(x: ($0.x - frame.minX) / frame.width,
                                     y: ($0.y - frame.minY) / frame.height) }
            }
        }
        return Self(contours: normalized, closed: closed)
    }

    static func object(nodes: [PathNode], closed: Bool) -> CanvasObject? {
        guard nodes.count >= (closed ? 3 : 2) else { return nil }
        var nodes = nodes
        if !closed {
            nodes[0].incoming = nil
            nodes[nodes.count - 1].outgoing = nil
        }
        guard let result = fit(nodes, closed: closed) else { return nil }
        let frame = result.frame
        var object = CanvasObject(kind: .path, x: Double(frame.minX), y: Double(frame.minY),
                                  width: Double(frame.width), height: Double(frame.height))
        object.vectorPath = result.path
        return object.isValid ? object : nil
    }
}

extension VectorPath {
    init?(converting source: CGPath, in frame: CGRect) {
        guard let pieces = Self.readContours(source), let first = pieces.first,
              pieces.allSatisfy({ $0.closed == first.closed }) else { return nil }
        self = Self.normalized(pieces.map(\.nodes), closed: first.closed, in: frame)
        guard isValid else { return nil }
    }

    struct Contour {
        let nodes: [PathNode]
        let closed: Bool
    }

    static func readContours(_ source: CGPath) -> [Contour]? {
        var result: [Contour] = []
        var nodes: [PathNode] = []
        var unsupported = false

        func finish(closed: Bool) {
            guard nodes.count > 1, let first = nodes.first, let last = nodes.last else {
                nodes.removeAll()
                return
            }
            if closed, first.anchor == last.anchor {
                nodes[0].incoming = last.incoming
                nodes.removeLast()
            }
            // Two-node curves can also enclose an area. Preserve them by splitting one segment.
            if closed, nodes.count == 2, nodes.contains(where: { $0.incoming != nil || $0.outgoing != nil }) {
                var start = nodes[0]
                var end = nodes[1]
                let segment = PathSegment(start: start.anchor.cgPoint, firstControl: start.outgoing?.cgPoint,
                                          secondControl: end.incoming?.cgPoint, end: end.anchor.cgPoint)
                let middle = segment.insert(at: 0.5, between: &start, and: &end)
                nodes = [start, middle, end]
            }
            if nodes.count >= (closed ? 3 : 2) { result.append(Contour(nodes: nodes, closed: closed)) }
            nodes.removeAll()
        }

        source.applyWithBlock { pointer in
            let element = pointer.pointee
            switch element.type {
            case .moveToPoint:
                finish(closed: false)
                nodes.append(PathNode(anchor: element.points[0]))
            case .addLineToPoint:
                nodes.append(PathNode(anchor: element.points[0]))
            case .addQuadCurveToPoint:
                guard let start = nodes.last?.anchor.cgPoint else { unsupported = true; return }
                let control = element.points[0]
                let end = element.points[1]
                let first = CGPoint(x: start.x + (control.x - start.x) * (2.0 / 3.0),
                                    y: start.y + (control.y - start.y) * (2.0 / 3.0))
                let second = CGPoint(x: end.x + (control.x - end.x) * (2.0 / 3.0),
                                     y: end.y + (control.y - end.y) * (2.0 / 3.0))
                nodes[nodes.count - 1].outgoing = PathPoint(first)
                var node = PathNode(anchor: end)
                node.incoming = PathPoint(second)
                nodes.append(node)
            case .addCurveToPoint:
                guard !nodes.isEmpty else { unsupported = true; return }
                nodes[nodes.count - 1].outgoing = PathPoint(element.points[0])
                var node = PathNode(anchor: element.points[2])
                node.incoming = PathPoint(element.points[1])
                nodes.append(node)
            case .closeSubpath:
                finish(closed: true)
            @unknown default:
                unsupported = true
            }
        }
        finish(closed: false)
        return unsupported ? nil : result
    }
}
