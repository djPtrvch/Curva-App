import CoreGraphics

enum PathEditMode: Equatable {
    case select, pen, pencil, brush, eraser, knife, warp, nodes

    var drawsFreehand: Bool { self == .pencil || self == .brush }
}

struct PathHandles {
    enum PointKind: CaseIterable {
        case anchor, incoming, outgoing
    }

    struct Target {
        let index: Int
        let kind: PointKind
    }

    let object: CanvasObject
    let path: VectorPath

    func target(at point: CGPoint, scale: CGFloat, anchorsOnly: Bool = false) -> Target? {
        var distance = 12 / scale
        var nearest: Target?
        let pointKinds: [PointKind] = anchorsOnly ? [.anchor] : PointKind.allCases
        for (index, node) in path.allNodes.enumerated() {
            for kind in pointKinds {
                guard let candidate = position(for: kind, in: node) else { continue }
                let separation = hypot(candidate.x - point.x, candidate.y - point.y)
                if separation < distance {
                    distance = separation
                    nearest = Target(index: index, kind: kind)
                }
            }
        }
        return nearest
    }

    func draw(in context: CGContext, scale: CGFloat, selectedIndex: Int?) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineWidth(1 / scale)
        context.setStrokeColor(CurvaTheme.orange.cgColor)
        for (index, node) in path.allNodes.enumerated() {
            guard let anchor = position(for: .anchor, in: node) else { continue }
            for kind in [PointKind.incoming, .outgoing] {
                guard let control = position(for: kind, in: node) else { continue }
                context.move(to: anchor)
                context.addLine(to: control)
                context.strokePath()
                let rect = marker(at: control, diameter: 7 / scale)
                context.setFillColor(CurvaTheme.orange.cgColor)
                context.fillEllipse(in: rect)
            }
            let selected = index == selectedIndex
            let diameter: CGFloat = selected ? 11 : 8
            let rect = marker(at: anchor, diameter: diameter / scale)
            context.setFillColor((selected ? CurvaTheme.orange : CurvaTheme.yellow).cgColor)
            context.fill(rect)
            context.stroke(rect)
        }
    }

    func moving(_ target: Target, by delta: CGPoint) -> CanvasObject? {
        let inverse = object.documentTransform.inverted()
        let origin = CGPoint.zero.applying(inverse)
        let tip = delta.applying(inverse)
        let dx = tip.x - origin.x
        let dy = tip.y - origin.y
        guard let location = path.nodeLocation(target.index) else { return nil }
        var contours = localContours
        var node = contours[location.contour][location.index]
        func translated(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x + dx, y: point.y + dy)
        }
        switch target.kind {
        case .anchor:
            node = node.mapping(translated)
        case .incoming:
            if let incoming = node.incoming {
                let moved = translated(incoming.cgPoint)
                node.incoming = PathPoint(moved)
                if node.smooth == true {
                    node.outgoing = oppositeHandle(of: moved, previous: node.outgoing, at: node.anchor.cgPoint)
                }
            }
        case .outgoing:
            if let outgoing = node.outgoing {
                let moved = translated(outgoing.cgPoint)
                node.outgoing = PathPoint(moved)
                if node.smooth == true {
                    node.incoming = oppositeHandle(of: moved, previous: node.incoming, at: node.anchor.cgPoint)
                }
            }
        }
        contours[location.contour][location.index] = node
        return refit(contours)
    }

    private func oppositeHandle(of moved: CGPoint, previous: PathPoint?, at anchor: CGPoint) -> PathPoint? {
        guard let previous else { return nil }
        let dx = anchor.x - moved.x
        let dy = anchor.y - moved.y
        let length = hypot(dx, dy)
        guard length > 0 else { return previous }
        let oldLength = hypot(previous.cgPoint.x - anchor.x, previous.cgPoint.y - anchor.y)
        let ratio = oldLength / length
        return PathPoint(CGPoint(x: anchor.x + dx * ratio, y: anchor.y + dy * ratio))
    }

    func inserting(at point: CGPoint, scale: CGFloat) -> CanvasObject? {
        guard path.nodeCount < VectorPath.maximumNodes else { return nil }
        let local = point.applying(object.documentTransform.inverted())
        var contours = localContours
        var distance = 12 / scale
        var nearest: (contour: Int, index: Int, parameter: CGFloat, segment: PathSegment)?
        for (contourIndex, nodes) in contours.enumerated() {
            let count = nodes.count
            let segments = path.closed ? count : count - 1
            for index in 0..<segments {
                let start = nodes[index]
                let end = nodes[(index + 1) % count]
                let segment = PathSegment(start: start.anchor.cgPoint, firstControl: start.outgoing?.cgPoint,
                                          secondControl: end.incoming?.cgPoint, end: end.anchor.cgPoint)
                if let hit = segment.nearest(to: local), hit.distance < distance {
                    nearest = (contourIndex, index, hit.parameter, segment)
                    distance = hit.distance
                }
            }
        }
        guard let nearest, nearest.parameter > 0.0001, nearest.parameter < 0.9999 else { return nil }
        var nodes = contours[nearest.contour]
        let after = (nearest.index + 1) % nodes.count
        var start = nodes[nearest.index]
        var end = nodes[after]
        let inserted = nearest.segment.insert(at: nearest.parameter, between: &start, and: &end)
        nodes[nearest.index] = start
        nodes[after] = end
        nodes.insert(inserted, at: nearest.index + 1)
        contours[nearest.contour] = nodes
        var edited = object
        edited.vectorPath = VectorPath.normalized(contours, closed: path.closed, in: object.localFrame)
        return edited.isValid ? edited : nil
    }

    func deleting(index: Int) -> CanvasObject? {
        guard path.canDeleteNode(index), let location = path.nodeLocation(index) else { return nil }
        var contours = localContours
        var nodes = contours[location.contour]
        nodes.remove(at: location.index)
        if !path.closed {
            nodes[0].incoming = nil
            nodes[nodes.count - 1].outgoing = nil
        }
        contours[location.contour] = nodes
        return refit(contours)
    }

    func settingSmooth(_ smooth: Bool, index: Int) -> CanvasObject? {
        guard let location = path.nodeLocation(index) else { return nil }
        var contours = localContours
        var nodes = contours[location.contour]
        let index = location.index
        let node = nodes[index]
        if smooth, node.smooth == true { return nil }
        if !smooth, node.incoming == nil, node.outgoing == nil { return nil }
        let before = index > 0 ? nodes[index - 1] : (path.closed ? nodes.last : nil)
        let after = index + 1 < nodes.count ? nodes[index + 1] : (path.closed ? nodes.first : nil)
        nodes[index] = smooth ? smoothed(node, before: before, after: after) : PathNode(anchor: node.anchor.cgPoint)
        contours[location.contour] = nodes
        return refit(contours)
    }

    private var localContours: [[PathNode]] {
        let frame = object.localFrame
        return path.contours.map { contour in
            contour.map { $0.mapping { VectorPath.position($0, in: frame) } }
        }
    }

    private func smoothed(_ node: PathNode, before: PathNode?, after: PathNode?) -> PathNode {
        let anchor = node.anchor.cgPoint
        let previous = before?.anchor.cgPoint ?? anchor
        let next = after?.anchor.cgPoint ?? anchor
        var direction = CGPoint(x: next.x - previous.x, y: next.y - previous.y)
        if direction == .zero {
            direction = CGPoint(x: next.x - anchor.x, y: next.y - anchor.y)
        }
        let length = hypot(direction.x, direction.y)
        guard length > 0 else { return node }
        // A single endpoint gets an off-axis handle so a straight segment can bend immediately.
        if before == nil || after == nil {
            direction = CGPoint(x: direction.x - direction.y / 2, y: direction.y + direction.x / 2)
        }
        let incoming = hypot(anchor.x - previous.x, anchor.y - previous.y) / (3 * length)
        let outgoing = hypot(next.x - anchor.x, next.y - anchor.y) / (3 * length)
        var edited = PathNode(anchor: anchor)
        edited.smooth = true
        if before != nil {
            edited.incoming = PathPoint(CGPoint(x: anchor.x - direction.x * incoming,
                                                y: anchor.y - direction.y * incoming))
        }
        if after != nil {
            edited.outgoing = PathPoint(CGPoint(x: anchor.x + direction.x * outgoing,
                                                y: anchor.y + direction.y * outgoing))
        }
        return edited
    }

    private func refit(_ contours: [[PathNode]]) -> CanvasObject? {
        guard let result = VectorPath.fit(contours: contours, closed: path.closed) else { return nil }
        let center = CGPoint(x: result.frame.midX, y: result.frame.midY).applying(object.documentTransform)
        var edited = object
        edited.width = Double(result.frame.width)
        edited.height = Double(result.frame.height)
        edited.x = Double(center.x) - edited.width / 2
        edited.y = Double(center.y) - edited.height / 2
        edited.vectorPath = result.path
        return edited.isValid ? edited : nil
    }

    private func position(for kind: PointKind, in node: PathNode) -> CGPoint? {
        let point: PathPoint?
        switch kind {
        case .anchor: point = node.anchor
        case .incoming: point = node.incoming
        case .outgoing: point = node.outgoing
        }
        return point.map {
            VectorPath.position($0.cgPoint, in: object.localFrame).applying(object.documentTransform)
        }
    }

    private func marker(at point: CGPoint, diameter: CGFloat) -> CGRect {
        CGRect(x: point.x - diameter / 2, y: point.y - diameter / 2, width: diameter, height: diameter)
    }
}
