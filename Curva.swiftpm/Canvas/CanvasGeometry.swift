import CoreGraphics
import Foundation

struct CanvasNavigationSample: Equatable {
    let center: CGPoint
    let distance: CGFloat

    init(first: CGPoint, second: CGPoint) {
        center = CGPoint(x: (first.x + second.x) / 2, y: (first.y + second.y) / 2)
        distance = hypot(first.x - second.x, first.y - second.y)
    }
}

struct CanvasViewport {
    static let minimumScale: CGFloat = 0.005
    static let maximumScale: CGFloat = 8

    var scale: CGFloat = 1
    var origin: CGPoint = .zero

    func documentPoint(at position: CGPoint) -> CGPoint {
        CGPoint(x: (position.x - origin.x) / scale, y: (position.y - origin.y) / scale)
    }

    func viewPoint(at position: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + position.x * scale, y: origin.y + position.y * scale)
    }

    func viewRect(for rect: CGRect) -> CGRect {
        CGRect(origin: viewPoint(at: rect.origin),
               size: CGSize(width: rect.width * scale, height: rect.height * scale))
    }

    mutating func zoom(by multiplier: CGFloat, around position: CGPoint) {
        let anchor = documentPoint(at: position)
        scale = min(Self.maximumScale, max(Self.minimumScale, scale * multiplier))
        origin = CGPoint(x: position.x - anchor.x * scale, y: position.y - anchor.y * scale)
    }

    mutating func navigate(from previous: CanvasNavigationSample, to current: CanvasNavigationSample) {
        if previous.distance >= 1, current.distance >= 1 {
            zoom(by: current.distance / previous.distance, around: previous.center)
        }
        origin.x += current.center.x - previous.center.x
        origin.y += current.center.y - previous.center.y
    }

    mutating func constrain(artboard: CGSize, in view: CGSize) {
        origin.x = Self.constrainedOffset(origin.x, page: artboard.width * scale, view: view.width)
        origin.y = Self.constrainedOffset(origin.y, page: artboard.height * scale, view: view.height)
    }

    private static func constrainedOffset(_ offset: CGFloat, page: CGFloat, view: CGFloat) -> CGFloat {
        let visible = min(44, min(view / 2, page))
        return max(visible - page, min(view - visible, offset))
    }

    mutating func fit(artboard: CGSize, in view: CGSize, scale preferredScale: CGFloat? = nil) {
        let fitScale = min(max(1, view.width - 48) / artboard.width, max(1, view.height - 48) / artboard.height)
        scale = min(Self.maximumScale, max(Self.minimumScale, preferredScale ?? fitScale))
        origin = CGPoint(x: (view.width - artboard.width * scale) / 2,
                         y: (view.height - artboard.height * scale) / 2)
    }
}

extension LayerHierarchy {
    func canvasObject(at point: CGPoint, in scope: UUID?, tolerance: CGFloat) -> CanvasObject? {
        var nearby: CanvasObject?
        var unfilled: CanvasObject?
        for row in rows(frontToBack: true) where !row.hidden && !row.locked && row.object.kind != .group {
            guard let id = selectableAncestor(of: row.id, in: scope), let layer = byID[id] else { continue }
            let object = row.object
            if object.contains(point, lineTolerance: 0) { return layer }
            if nearby == nil, tolerance > 0, object.contains(point, lineTolerance: tolerance) {
                nearby = layer
            }
            if unfilled == nil, object.containsUnfilledInterior(point) {
                unfilled = layer
            }
        }
        return nearby ?? unfilled
    }
}

extension CanvasObject {
    var localFrame: CGRect {
        CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2, width: CGFloat(width), height: CGFloat(height))
    }

    var documentTransform: CGAffineTransform {
        CGAffineTransform(translationX: CGFloat(x + width / 2), y: CGFloat(y + height / 2))
            .rotated(by: CGFloat(rotation) * .pi / 180)
            .scaledBy(x: flippedHorizontally ? -1 : 1, y: flippedVertically ? -1 : 1)
    }

    var localPath: CGPath {
        let frame = localFrame
        let path: CGPath
        switch kind {
        case .image, .text, .group:
            path = CGPath(rect: frame, transform: nil)
        case .rectangle, .roundedRectangle:
            path = rectanglePath(in: frame)
        case .polygon:
            path = (polygon ?? PolygonSettings()).path(in: frame)
        case .ellipse:
            path = CGPath(ellipseIn: frame, transform: nil)
        case .path:
            path = vectorPath?.path(in: frame) ?? CGMutablePath()
        case .line:
            let line = CGMutablePath()
            line.move(to: CGPoint(x: frame.minX, y: frame.minY))
            line.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            path = line
        }

        return path
    }

    var documentPath: CGPath {
        let path = localPath
        var transform = documentTransform
        return path.copy(using: &transform) ?? path
    }

    private func rectanglePath(in frame: CGRect) -> CGPath {
        // Keep the original paths for rectangles with no custom corner edits.
        guard cornerRadii != nil || uniformCornerRadius != nil else {
            if kind == .rectangle { return CGPath(rect: frame, transform: nil) }
            let radius = min(frame.width, frame.height) / 8
            return CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }

        let points = [
            CGPoint(x: frame.minX, y: frame.minY),
            CGPoint(x: frame.maxX, y: frame.minY),
            CGPoint(x: frame.maxX, y: frame.maxY),
            CGPoint(x: frame.minX, y: frame.maxY)
        ]
        let midpoints = [
            CGPoint(x: frame.midX, y: frame.minY),
            CGPoint(x: frame.maxX, y: frame.midY),
            CGPoint(x: frame.midX, y: frame.maxY),
            CGPoint(x: frame.minX, y: frame.midY)
        ]
        let radii = effectiveCornerRadii
        let path = CGMutablePath()
        path.move(to: midpoints[3])
        for (index, corner) in RectangleCorner.allCases.enumerated() {
            let radius = CGFloat(radii[corner])
            if radius > 0 {
                path.addArc(tangent1End: points[index], tangent2End: midpoints[index], radius: radius)
            } else {
                path.addLine(to: points[index])
            }
            path.addLine(to: midpoints[index])
        }
        path.closeSubpath()
        return path
    }

    func contains(_ point: CGPoint, lineTolerance: CGFloat) -> Bool {
        let path = documentPath
        let appearance = style ?? .fallback(for: self)
        let hasInterior = !isOpenPath && (kind == .image || kind == .text || appearance.fill != .none)
        if hasInterior && path.contains(point) { return true }
        let stroke = appearance.stroke
        if stroke.width == 0 {
            guard hasInterior, lineTolerance > 0,
                  path.boundingBoxOfPath.insetBy(dx: -lineTolerance, dy: -lineTolerance).contains(point) else { return false }
            return path.copy(strokingWithWidth: lineTolerance * 2, lineCap: .round,
                             lineJoin: .round, miterLimit: ShapeStroke.miterLimit).contains(point)
        }
        if !isOpenPath, let placement = stroke.placement, placement != .center {
            let margin = max(CGFloat(stroke.width), lineTolerance) * ShapeStroke.miterLimit
            guard path.boundingBoxOfPath.insetBy(dx: -margin, dy: -margin).contains(point) else { return false }
            let centerline = strokeCenterline(for: path, placement: placement)
            if let outline = stroke.placedOutline(for: path, centerline: centerline) {
                if outline.contains(point) { return true }
                guard lineTolerance > 0 else { return false }
                let tolerance = centerline.copy(strokingWithWidth: lineTolerance * 2, lineCap: stroke.cgCap,
                                          lineJoin: stroke.cgJoin, miterLimit: ShapeStroke.miterLimit)
                return tolerance.contains(point)
            }
        }
        let markers = strokeMarkers(for: stroke)
        if markers.contains(where: { $0.ink.contains(point) }) { return true }
        if markers.contains(where: { $0.clearance?.contains(point) == true }) { return false }
        if isOpenPath, appearance.stroke.needsOutline {
            let margin = max(CGFloat(appearance.stroke.width) * ShapeStroke.miterLimit, lineTolerance)
            guard path.boundingBoxOfPath.insetBy(dx: -margin, dy: -margin).contains(point) else { return false }
        }
        let outline = isOpenPath ? ProfiledStroke.outline(for: path, stroke: appearance.stroke) : nil
        if let outline, outline.contains(point) { return true }
        let strokeWidth: CGFloat = outline == nil ? CGFloat(appearance.stroke.width) : 0
        return path.copy(strokingWithWidth: max(strokeWidth, lineTolerance * 2),
                         lineCap: appearance.stroke.cgCap, lineJoin: appearance.stroke.cgJoin,
                         miterLimit: ShapeStroke.miterLimit).contains(point)
    }

    func containsUnfilledInterior(_ point: CGPoint) -> Bool {
        guard !isOpenPath, let style, style.fill == .none, style.stroke.width > 0 else { return false }
        return documentPath.contains(point)
    }
}


extension ShapeStroke {
    static let miterLimit: CGFloat = 4

    var cgCap: CGLineCap {
        switch startCap {
        case .butt: .butt
        case .round: .round
        case .square: .square
        }
    }

    var cgJoin: CGLineJoin {
        switch join ?? .round {
        case .miter: .miter
        case .round: .round
        case .bevel: .bevel
        }
    }
}

extension ShapeStroke {
    var safeDashLengths: [CGFloat] { [CGFloat(max(dash, 0.25)), CGFloat(max(gap, 0.25))] }

    func placedOutline(for path: CGPath, centerline: CGPath? = nil) -> CGPath? {
        let placement = placement ?? .center
        guard placement != .center, width > 0 else { return nil }
        let boundary = centerline ?? path
        let dashed = dash > 0 ? boundary.copy(dashingWithPhase: 0, lengths: safeDashLengths) : boundary
        let outline = dashed.copy(strokingWithWidth: CGFloat(width * 2), lineCap: cgCap,
                                      lineJoin: cgJoin, miterLimit: Self.miterLimit).normalized(using: .winding)
        let fill = path.normalized(using: .winding)
        if placement == .inside {
            return outline.intersection(fill, using: .winding)
        }
        return outline.subtracting(fill, using: .winding)
    }
}
