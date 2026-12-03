import CoreGraphics
import Foundation

struct VectorEraser {
    let centerline: CGPath
    let firstPoint: CGPoint
    let diameter: CGFloat

    func apply(to artboard: inout Artboard, scope: UUID?) -> Bool {
        guard diameter.isFinite, (1...CGFloat(ShapeStroke.maximumDrawingWidth)).contains(diameter) else { return false }
        let hierarchy = LayerHierarchy(artboard.objects)
        let editable = Set(hierarchy.rows().filter { !$0.hidden && !$0.locked }.map(\.id))
        let original = artboard.objects
        let result = original.flatMap { object -> [CanvasObject] in
            guard editable.contains(object.id),
                  hierarchy.selectableAncestor(of: object.id, in: scope) != nil else { return [object] }
            switch object.kind {
            case .image, .text, .group: return [object]
            default: return erase(object) ?? [object]
            }
        }
        guard result != original else { return false }
        artboard.objects = result
        return true
    }

    private func erase(_ object: CanvasObject) -> [CanvasObject]? {
        var style = object.style ?? .fallback(for: object)
        guard style.opacity > 0 else { return nil }

        let source = object.localPath
        var transform = object.documentTransform.inverted()
        if object.isOpenPath {
            guard style.stroke.width > 0 else { return nil }
            guard let mask = sweep(width: diameter).copy(using: &transform),
                  source.boundingBoxOfPath.insetBy(dx: -0.001, dy: -0.001).intersects(mask.boundingBoxOfPath),
                  !source.lineIntersection(mask, using: .winding).isEmpty else { return nil }
            let result = source.lineSubtracting(mask, using: .winding)
            return openPieces(result, original: source, object: object, style: style)
        }

        let fill: CGPath
        let pad: CGFloat
        if style.fill == .none {
            guard style.stroke.width > 0 else { return nil }
            let rim = object.strokeCenterline(for: source, placement: style.stroke.placement)
            fill = strokeOutline(style.stroke, path: source, centerline: rim)
            style.customFill = style.stroke.customColor ?? style.stroke.color.rgba
            style.fill = .solid
            style.stroke = ShapeStroke()
            pad = 0
        } else {
            fill = source
            let width = CGFloat(style.stroke.width)
            switch style.stroke.placement ?? .center {
            case .inside: pad = 0
            case .center: pad = width
            case .outside: pad = width * 2
            }
        }
        guard let mask = sweep(width: diameter + pad).copy(using: &transform),
              fill.boundingBoxOfPath.intersects(mask.boundingBoxOfPath),
              !fill.intersection(mask, using: .winding).isEmpty else { return nil }
        let result = fill.subtracting(mask, using: .winding)
        if result.isEmpty { return [] }
        guard let path = VectorPath(converting: result, in: object.localFrame), path.closed,
              var edited = object.replacingGeometry(with: path) else { return nil }
        edited.style = style
        return edited.isValid ? [edited] : nil
    }

    private func sweep(width: CGFloat) -> CGPath {
        if centerline.isEmpty {
            let frame = CGRect(x: firstPoint.x - width / 2, y: firstPoint.y - width / 2, width: width, height: width)
            return CGPath(ellipseIn: frame, transform: nil)
        }
        return centerline.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
    }

    private func strokeOutline(_ stroke: ShapeStroke, path: CGPath, centerline: CGPath) -> CGPath {
        if let outline = stroke.placedOutline(for: path, centerline: centerline) { return outline }
        let center = stroke.dash > 0 ? path.copy(dashingWithPhase: 0, lengths: stroke.safeDashLengths) : path
        return center.copy(strokingWithWidth: CGFloat(stroke.width), lineCap: stroke.cgCap,
                           lineJoin: stroke.cgJoin, miterLimit: ShapeStroke.miterLimit)
    }

    private func openPieces(_ result: CGPath, original: CGPath, object: CanvasObject, style: LayerStyle) -> [CanvasObject]? {
        guard let pieces = VectorPath.readContours(result),
              let originalNodes = VectorPath.readContours(original)?.first?.nodes,
              let originalFirst = originalNodes.first?.anchor, let originalLast = originalNodes.last?.anchor
        else { return nil }
        var objects: [CanvasObject] = []
        for piece in pieces {
            guard !piece.closed, let first = piece.nodes.first?.anchor, let last = piece.nodes.last?.anchor,
                  let fitted = VectorPath.fit(piece.nodes, closed: false),
                  var edited = object.replacingGeometry(with: fitted.path) else { return nil }
            let center = CGPoint(x: fitted.frame.midX, y: fitted.frame.midY).applying(object.documentTransform)
            edited.width = Double(fitted.frame.width)
            edited.height = Double(fitted.frame.height)
            edited.x = Double(center.x) - edited.width / 2
            edited.y = Double(center.y) - edited.height / 2

            var appearance = style
            func originalEnd(_ point: PathPoint) -> (StrokeMarker, Double?) {
                if hypot(point.x - originalFirst.x, point.y - originalFirst.y) < 0.0001 {
                    return (style.stroke.termination(atStart: true), style.stroke.startMarkerScale)
                }
                if hypot(point.x - originalLast.x, point.y - originalLast.y) < 0.0001 {
                    return (style.stroke.termination(atStart: false), style.stroke.endMarkerScale)
                }
                return (.butt, nil)
            }
            let start = originalEnd(first)
            let end = originalEnd(last)
            appearance.stroke.startMarker = start.0
            appearance.stroke.startMarkerScale = start.1
            appearance.stroke.endMarker = end.0
            appearance.stroke.endMarkerScale = end.1
            edited.style = appearance
            if !objects.isEmpty {
                edited = edited.copy(withID: UUID(), parent: object.parentID, offset: 0)
            }
            guard edited.isValid else { return nil }
            objects.append(edited)
        }
        return objects
    }
}
