import CoreGraphics
import Foundation

extension CanvasObject {
    var canOutlineStroke: Bool {
        switch kind {
        case .rectangle, .roundedRectangle, .ellipse, .polygon, .line, .path:
            return (style ?? .fallback(for: self)).stroke.width > 0
        case .image, .text, .group:
            return false
        }
    }

    private func strokeOutline(using stroke: ShapeStroke) -> CGPath {
        let path = documentPath
        if !isOpenPath, let placed = stroke.placedOutline(for: path) { return placed }

        let centerline = stroke.dash > 0 ? path.copy(dashingWithPhase: 0, lengths: stroke.safeDashLengths) : path
        var outline: CGPath
        if isOpenPath, let profile = ProfiledStroke.outline(for: path, stroke: stroke) {
            if stroke.dash > 0 {
                let clip = centerline.copy(strokingWithWidth: CGFloat(stroke.width), lineCap: .square,
                                           lineJoin: stroke.cgJoin, miterLimit: ShapeStroke.miterLimit)
                outline = profile.intersection(clip, using: .winding)
            } else {
                outline = profile
            }
        } else {
            outline = centerline.copy(strokingWithWidth: CGFloat(stroke.width), lineCap: stroke.cgCap,
                                      lineJoin: stroke.cgJoin, miterLimit: ShapeStroke.miterLimit)
        }

        let markers = strokeMarkers(for: stroke)
        for marker in markers {
            if let clearance = marker.clearance {
                outline = outline.subtracting(clearance, using: .winding)
            }
        }
        for marker in markers {
            outline = outline.union(marker.ink, using: .winding)
        }
        return outline
    }

    func outlinedStroke() -> CanvasObject? {
        guard canOutlineStroke else { return nil }
        let appearance = style ?? .fallback(for: self)
        var outline = strokeOutline(using: appearance.stroke)
        if let mask = appearance.mask {
            var transform = documentTransform
            let clip = mask == .ellipse ? CGPath(ellipseIn: localFrame, transform: &transform)
                : CGPath(rect: localFrame, transform: &transform)
            outline = outline.intersection(clip, using: .winding)
        }
        let boundary = outline.normalized(using: .winding)
        guard let contours = VectorPath.readContours(boundary), contours.allSatisfy(\.closed),
              let fitted = VectorPath.fit(contours: contours.map(\.nodes), closed: true) else { return nil }

        var result = self
        result.x = Double(fitted.frame.minX)
        result.y = Double(fitted.frame.minY)
        result.width = Double(fitted.frame.width)
        result.height = Double(fitted.frame.height)
        result.rotation = 0
        result.flippedHorizontally = false
        result.flippedVertically = false
        result.color = appearance.stroke.color
        var ink = appearance
        ink.fill = .solid
        ink.customFill = appearance.stroke.customColor
        ink.stroke = ShapeStroke()
        ink.mask = nil
        result.style = ink
        return result.replacingGeometry(with: fitted.path)
    }
}

extension Artboard {
    mutating func outlineStroke(_ id: UUID) -> UUID? {
        guard let index = objects.firstIndex(where: { $0.id == id }),
              let row = LayerHierarchy(objects).rows().first(where: { $0.id == id }),
              !row.hidden, !row.locked, var outline = row.object.outlinedStroke() else { return nil }

        let source = row.object
        var fill = source.style ?? .fallback(for: source)
        if source.isOpenPath || fill.fill == .none {
            objects[index] = outline
            return outline.id
        }

        var result = self
        outline = outline.copy(withID: UUID(), parent: source.parentID, offset: 0)
        outline.layerName = "Stroke Outline"
        fill.stroke.width = 0
        let needsGroup = fill.opacity < 1 || fill.blend != .normal || fill.effects?.isActive == true
        var composite = LayerStyle()
        if needsGroup {
            composite.opacity = fill.opacity
            composite.blend = fill.blend
            composite.effects = fill.effects
            fill.opacity = 1
            fill.blend = .normal
            fill.effects = nil
            outline.style?.opacity = 1
            outline.style?.blend = .normal
            outline.style?.effects = nil
        }

        result.objects[index].style = fill
        result.objects.insert(outline, at: index + 1)
        if needsGroup {
            guard let group = result.groupLayers([source.id, outline.id]),
                  let groupIndex = result.objects.firstIndex(where: { $0.id == group }) else { return nil }
            result.objects[groupIndex].style = composite
        }
        self = result
        return outline.id
    }
}
