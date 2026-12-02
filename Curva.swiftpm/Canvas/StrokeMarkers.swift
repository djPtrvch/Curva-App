import CoreGraphics

struct StrokeMarkerGeometry {
    let ink: CGPath
    let clearance: CGPath?

    init?(style: StrokeMarker, from inward: CGPoint, to endpoint: CGPoint, width: CGFloat) {
        let dx = endpoint.x - inward.x
        let dy = endpoint.y - inward.y
        let distance = hypot(dx, dy)
        guard style.decorates, width > 0, distance > 0 else { return nil }

        func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            let x = endpoint.x + (along * dx - across * dy) * width / distance
            let y = endpoint.y + (along * dy + across * dx) * width / distance
            return CGPoint(x: x, y: y)
        }

        let marker = CGMutablePath()
        clearance = style == .ring ? CGPath(ellipseIn: Self.circle(at: endpoint, radius: width * 1.2), transform: nil) : nil
        switch style {
        case .none, .butt, .round, .square:
            return nil
        case .sharpArrow:
            marker.move(to: point(0.65, 0))
            marker.addLine(to: point(-3.65, 2.6))
            marker.addLine(to: point(-3.65, -2.6))
            marker.closeSubpath()
            ink = marker
        case .draftingArrow:
            let tip: CGFloat = 0.4
            let arm: CGFloat = 2.8
            marker.move(to: point(tip - arm, arm))
            marker.addLine(to: point(tip, 0))
            marker.addLine(to: point(tip - arm, -arm))
            ink = marker.copy(strokingWithWidth: width * 0.65, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
        case .dot:
            ink = CGPath(ellipseIn: Self.circle(at: endpoint, radius: width * 1.25), transform: nil)
        case .ring:
            marker.addEllipse(in: Self.circle(at: endpoint, radius: width * 1.55))
            ink = marker.copy(strokingWithWidth: width * 0.7, lineCap: .round, lineJoin: .round, miterLimit: 4)
        }
    }

    private static func circle(at center: CGPoint, radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }
}

extension CanvasObject {
    func strokeMarkers(for stroke: ShapeStroke) -> [StrokeMarkerGeometry] {
        guard isOpenPath, stroke.hasMarkers, stroke.width > 0 else { return [] }
        let start = stroke.startMarker ?? .none
        let end = stroke.endMarker ?? .none
        let frame = localFrame
        let transform = documentTransform
        let width = CGFloat(stroke.width)
        let nodes: [PathNode]
        if kind == .line {
            nodes = [PathNode(anchor: CGPoint(x: frame.minX, y: frame.minY)),
                     PathNode(anchor: CGPoint(x: frame.maxX, y: frame.maxY))]
        } else {
            guard let vectorPath, vectorPath.nodes.count >= 2 else { return [] }
            nodes = vectorPath.nodes.map { $0.mapping { VectorPath.position($0, in: frame) } }
        }
        let last = nodes.count - 1
        let fromStart = nodes.dropFirst().lazy.flatMap { node -> [PathPoint] in
            [node.incoming, node.anchor, node.outgoing].compactMap { $0 }
        }
        let fromEnd = nodes.dropLast().reversed().lazy.flatMap { node -> [PathPoint] in
            [node.outgoing, node.anchor, node.incoming].compactMap { $0 }
        }

        func marker(_ style: StrokeMarker, at anchor: PathPoint, inward: PathPoint?, scale: Double?) -> StrokeMarkerGeometry? {
            guard style.decorates, let inward else { return nil }
            return StrokeMarkerGeometry(style: style, from: inward.cgPoint.applying(transform),
                                        to: anchor.cgPoint.applying(transform), width: width * CGFloat(scale ?? 1))
        }

        let first = nodes[0]
        let final = nodes[last]
        let startDirection = first.outgoing.flatMap { $0 == first.anchor ? nil : $0 }
            ?? fromStart.first { $0 != first.anchor }
        let endDirection = final.incoming.flatMap { $0 == final.anchor ? nil : $0 }
            ?? fromEnd.first { $0 != final.anchor }
        return [marker(start, at: first.anchor, inward: startDirection, scale: stroke.startMarkerScale),
                marker(end, at: final.anchor, inward: endDirection, scale: stroke.endMarkerScale)].compactMap { $0 }
    }

    var decoratedPathBounds: CGRect {
        let stroke = (style ?? .fallback(for: self)).stroke
        return strokeMarkers(for: stroke).reduce(documentPath.boundingBoxOfPath) {
            $0.union($1.ink.boundingBoxOfPath)
        }
    }
}
