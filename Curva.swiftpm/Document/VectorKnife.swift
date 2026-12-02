import CoreGraphics
import Foundation

struct VectorKnife {
    let start: CGPoint
    let end: CGPoint
    private static let tolerance: CGFloat = 0.0001

    func apply(to artboard: inout Artboard, objectID: UUID) -> Bool {
        guard let index = artboard.objects.firstIndex(where: { $0.id == objectID }),
              let row = LayerHierarchy(artboard.objects).rows().first(where: { $0.id == objectID }),
              !row.hidden, !row.locked, let parts = cut(row.object) else { return false }
        artboard.objects.replaceSubrange(index...index, with: parts)
        return true
    }

    private func cut(_ object: CanvasObject) -> [CanvasObject]? {
        switch object.kind {
        case .image, .text, .group: return nil
        default: break
        }
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length.isFinite, length > Self.tolerance else { return nil }

        let toLocal = object.documentTransform.inverted()
        let origin = start.applying(toLocal)
        let tip = end.applying(toLocal)
        let dx = (tip.x - origin.x) / length
        let dy = (tip.y - origin.y) / length
        var toKnife = CGAffineTransform(a: dx, b: -dy, c: dy, d: dx,
                                        tx: -dx * origin.x - dy * origin.y,
                                        ty: dy * origin.x - dx * origin.y)
        guard let source = object.localPath.copy(using: &toKnife) else { return nil }
        let bounds = source.boundingBoxOfPath
        guard bounds.minY < -Self.tolerance, bounds.maxY > Self.tolerance,
              bounds.maxX >= 0, bounds.minX <= length else { return nil }

        let left = bounds.minX - 1
        let width = bounds.width + 2
        let above = CGPath(rect: CGRect(x: left, y: 0, width: width, height: bounds.maxY + 1), transform: nil)
        let below = CGPath(rect: CGRect(x: left, y: bounds.minY - 1, width: width, height: 1 - bounds.minY), transform: nil)
        var toOriginal = toKnife.inverted()
        if object.isOpenPath {
            return cutOpen(object, source: source, sides: [above, below], length: length, toOriginal: toOriginal)
        }

        let edge = CGMutablePath()
        edge.move(to: CGPoint(x: left, y: 0))
        edge.addLine(to: CGPoint(x: left + width, y: 0))
        let crossings = edge.lineIntersection(source, using: .winding).boundingBoxOfPath
        guard !crossings.isNull, crossings.width > Self.tolerance,
              covered(crossings.minX, by: length), covered(crossings.maxX, by: length) else { return nil }

        var parts: [CanvasObject] = []
        let style = object.style ?? .fallback(for: object)
        for side in [above, below] {
            let half = source.intersection(side, using: .winding)
            guard !half.isEmpty, let path = half.copy(using: &toOriginal),
                  let contours = VectorPath.readContours(path), !contours.isEmpty,
                  contours.allSatisfy(\.closed) else { return nil }
            let preservesFrame = style.mask != nil || [.linear, .radial, .angular].contains(style.fill)
            let part = preservesFrame
                ? VectorPath(converting: path, in: object.localFrame).flatMap { object.replacingGeometry(with: $0) }
                : fittedPart(object, contours: contours.map(\.nodes), closed: true)
            guard let part else { return nil }
            parts.append(part)
        }
        parts[1] = parts[1].copy(withID: UUID(), parent: object.parentID, offset: 0)
        return parts
    }

    private func cutOpen(
        _ object: CanvasObject, source: CGPath, sides: [CGPath], length: CGFloat, toOriginal: CGAffineTransform
    ) -> [CanvasObject]? {
        guard let original = VectorPath.readContours(source)?.first?.nodes,
              let originalStart = original.first?.anchor, let originalEnd = original.last?.anchor else { return nil }
        var pieces: [[PathNode]] = []
        for side in sides {
            let half = source.lineIntersection(side, using: .winding)
            guard let contours = VectorPath.readContours(half), !contours.isEmpty else { return nil }
            for contour in contours {
                guard !contour.closed, let first = contour.nodes.first, let last = contour.nodes.last,
                      [first.anchor, last.anchor].allSatisfy({ point in
                          samePoint(point, originalStart) || samePoint(point, originalEnd)
                              || (abs(CGFloat(point.y)) <= Self.tolerance && covered(CGFloat(point.x), by: length))
                      }) else { return nil }
                pieces.append(contour.nodes)
            }
        }

        var result: [CanvasObject] = []
        let style = object.style ?? .fallback(for: object)
        for piece in pieces {
            guard let first = piece.first?.anchor, let last = piece.last?.anchor else { return nil }
            let nodes = piece.map { $0.mapping { $0.applying(toOriginal) } }
            guard var objectPart = fittedPart(object, contours: [nodes], closed: false) else { return nil }
            var partStyle = style
            func termination(_ point: PathPoint) -> (StrokeMarker, Double?) {
                if samePoint(point, originalStart) { return (style.stroke.termination(atStart: true), style.stroke.startMarkerScale) }
                if samePoint(point, originalEnd) { return (style.stroke.termination(atStart: false), style.stroke.endMarkerScale) }
                return (.butt, nil)
            }
            let start = termination(first)
            let end = termination(last)
            partStyle.stroke.startMarker = start.0
            partStyle.stroke.startMarkerScale = start.1
            partStyle.stroke.endMarker = end.0
            partStyle.stroke.endMarkerScale = end.1
            objectPart.style = partStyle
            if !result.isEmpty { objectPart = objectPart.copy(withID: UUID(), parent: object.parentID, offset: 0) }
            result.append(objectPart)
        }
        return result
    }

    private func fittedPart(_ object: CanvasObject, contours: [[PathNode]], closed: Bool) -> CanvasObject? {
        guard let fitted = VectorPath.fit(contours: contours, closed: closed) else { return nil }
        let center = CGPoint(x: fitted.frame.midX, y: fitted.frame.midY).applying(object.documentTransform)
        var framed = object
        framed.width = Double(fitted.frame.width)
        framed.height = Double(fitted.frame.height)
        framed.x = Double(center.x) - framed.width / 2
        framed.y = Double(center.y) - framed.height / 2
        return framed.replacingGeometry(with: fitted.path)
    }

    private func covered(_ position: CGFloat, by length: CGFloat) -> Bool {
        position >= -Self.tolerance && position <= length + Self.tolerance
    }

    private func samePoint(_ first: PathPoint, _ second: PathPoint) -> Bool {
        hypot(first.x - second.x, first.y - second.y) <= Double(Self.tolerance)
    }
}
