import CoreGraphics
import UIKit

enum ShapeSide: Int, CaseIterable {
    case start = -1
    case middle = 0
    case end = 1

    func coordinate(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
        switch self {
        case .start: low
        case .middle: (low + high) / 2
        case .end: high
        }
    }
}

enum ShapeHandle: Equatable {
    case resize(ShapeSide, ShapeSide)
    case rotate
    case round(RectangleCorner)
    case roundPolygon(Int)
}

struct ShapeHandles {
    let object: CanvasObject
    let viewport: CanvasViewport
    private let polygonVertices: [CGPoint]
    private let polygonCenter: CGPoint

    init(object: CanvasObject, viewport: CanvasViewport) {
        self.object = object
        self.viewport = viewport
        let vertices = object.polygon?.fittedVertices(in: object.localFrame) ?? []
        polygonVertices = vertices
        let count = CGFloat(max(1, vertices.count))
        polygonCenter = CGPoint(x: vertices.reduce(CGFloat.zero) { $0 + $1.x } / count,
                                y: vertices.reduce(CGFloat.zero) { $0 + $1.y } / count)
    }

    var outline: [CGPoint] {
        RectangleCorner.allCases.map { screenPoint(localPoint(horizontal: $0.horizontal, vertical: $0.vertical)) }
    }

    var handles: [ShapeHandle] {
        var result: [ShapeHandle] = [.rotate]
        for x in ShapeSide.allCases {
            for y in ShapeSide.allCases where x != .middle || y != .middle {
                result.append(.resize(x, y))
            }
        }
        let visibleSize = min(object.localFrame.width, object.localFrame.height) * viewport.scale
        guard visibleSize >= 72 else { return result }
        if object.canRoundCorners {
            result += RectangleCorner.allCases.map { .round($0) }
        } else if !polygonVertices.isEmpty {
            var occupied = result.map { position(of: $0) }
            for index in polygonVertices.indices {
                let handle = ShapeHandle.roundPolygon(index)
                let center = position(of: handle)
                if occupied.allSatisfy({ hypot(center.x - $0.x, center.y - $0.y) >= 27 }) {
                    result.append(handle)
                    occupied.append(center)
                }
            }
        }
        return result
    }

    var rotationBase: CGPoint { screenPoint(localPoint(horizontal: .middle, vertical: .start)) }

    func position(of handle: ShapeHandle) -> CGPoint {
        switch handle {
        case .resize(let x, let y):
            return screenPoint(localPoint(horizontal: x, vertical: y))
        case .rotate:
            var local = localPoint(horizontal: .middle, vertical: .start)
            local.y -= 30 / viewport.scale
            return screenPoint(local)
        case .round(let corner):
            var local = localPoint(horizontal: corner.horizontal, vertical: corner.vertical)
            let inset: CGFloat = 22 / viewport.scale
            local.x -= inset * CGFloat(corner.horizontal.rawValue)
            local.y -= inset * CGFloat(corner.vertical.rawValue)
            return screenPoint(local)
        case .roundPolygon(let index):
            let corner = polygonVertices[index]
            let inward = polygonInward(from: corner)
            let inset = min(28 / viewport.scale, hypot(polygonCenter.x - corner.x, polygonCenter.y - corner.y) * 0.6)
            return screenPoint(CGPoint(x: corner.x + inset * inward.x, y: corner.y + inset * inward.y))
        }
    }

    func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }

        let points = outline
        context.setStrokeColor(CurvaTheme.selectionGray.cgColor)
        context.setLineWidth(1)
        context.addLines(between: points)
        context.closePath()
        context.move(to: rotationBase)
        context.addLine(to: position(of: .rotate))
        context.strokePath()

        for handle in handles {
            let center = position(of: handle)
            let radius: CGFloat = handle == .rotate ? 8 : 6
            let rect = CGRect(x: center.x - radius, y: center.y - radius,
                              width: radius * 2, height: radius * 2)
            let path: CGPath
            let fill: UIColor
            let border: UIColor
            switch handle {
            case .resize:
                path = CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil)
                fill = CurvaTheme.selectionGray
                border = CurvaTheme.graphite
            case .rotate:
                path = CGPath(ellipseIn: rect, transform: nil)
                fill = CurvaTheme.orange
                border = CurvaTheme.graphite
            case .round, .roundPolygon:
                path = CGPath(ellipseIn: rect, transform: nil)
                fill = .white
                border = CurvaTheme.graphite
            }
            context.addPath(path)
            context.setFillColor(fill.cgColor)
            context.setStrokeColor(border.cgColor)
            context.drawPath(using: .fillStroke)
        }
    }

    func target(at point: CGPoint) -> ShapeHandle? {
        var closest: ShapeHandle?
        var best = CGFloat.infinity
        for handle in handles {
            let position = position(of: handle)
            let distance = hypot(position.x - point.x, position.y - point.y)
            let hitRadius: CGFloat = handle == .rotate ? 14 : 12
            if distance <= hitRadius, distance < best {
                best = distance
                closest = handle
            }
        }
        return closest
    }

    func editing(_ handle: ShapeHandle, by screenDelta: CGPoint, constrainSize: Bool = false) -> CanvasObject {
        guard screenDelta != .zero || constrainSize else { return object }
        let worldDelta = CGPoint(x: screenDelta.x / viewport.scale, y: screenDelta.y / viewport.scale)
        let inverse = object.documentTransform.inverted()
        let moved = worldDelta.applying(inverse)
        let origin = CGPoint.zero.applying(inverse)
        let localDelta = CGPoint(x: moved.x - origin.x, y: moved.y - origin.y)
        var edited = object
        switch handle {
        case .resize(let x, let y):
            let frame = object.localFrame
            var horizontal = resizedAxis(x, low: frame.minX, high: frame.maxX, delta: localDelta.x)
            var vertical = resizedAxis(y, low: frame.minY, high: frame.maxY, delta: localDelta.y)
            let width = horizontal.upperBound - horizontal.lowerBound
            let height = vertical.upperBound - vertical.lowerBound
            if constrainSize, let raster = object.raster {
                let size = proportionalSize(width: width, height: height, horizontal: x, vertical: y, raster: raster)
                horizontal = anchoredAxis(x, within: horizontal, length: size.width)
                vertical = anchoredAxis(y, within: vertical, length: size.height)
                edited.width = Double(size.width)
                edited.height = Double(size.height)
            } else if constrainSize {
                let side: CGFloat
                if x == .middle { side = height }
                else if y == .middle { side = width }
                else { side = (width + height) / 2 }
                horizontal = anchoredAxis(x, within: horizontal, length: side)
                vertical = anchoredAxis(y, within: vertical, length: side)
                edited.width = Double(side)
                edited.height = Double(side)
            } else {
                edited.width = Double(width)
                edited.height = Double(height)
            }
            let center = CGPoint(x: (horizontal.lowerBound + horizontal.upperBound) / 2,
                                 y: (vertical.lowerBound + vertical.upperBound) / 2)
                .applying(object.documentTransform)
            edited.x = Double(center.x) - edited.width / 2
            edited.y = Double(center.y) - edited.height / 2
        case .rotate:
            let center = screenPoint(.zero)
            let start = position(of: .rotate)
            let x = start.x - center.x
            let y = start.y - center.y
            let nextX = x + screenDelta.x
            let nextY = y + screenDelta.y
            guard hypot(nextX, nextY) >= 1 else { return object }
            let turn = atan2(nextY, nextX) - atan2(y, x)
            edited.rotation = (object.rotation + Double(turn) * 180 / .pi).remainder(dividingBy: 360)
        case .round(let corner):
            guard object.canRoundCorners else { return object }
            let effective = object.effectiveCornerRadii
            let inward = -(localDelta.x * CGFloat(corner.horizontal.rawValue) + localDelta.y * CGFloat(corner.vertical.rawValue)) / 2
            let limit = min(object.width, object.height) / 2
            let radius = min(limit, max(0, effective[corner] + Double(inward)))
            guard radius != effective[corner] else { return object }
            edited.setRectangleRadius(radius, at: corner)
        case .roundPolygon(let index):
            guard var polygon = object.polygon, polygonVertices.indices.contains(index) else { return object }
            let inward = polygonInward(from: polygonVertices[index])
            let change = localDelta.x * inward.x + localDelta.y * inward.y
            let limit = Double(polygon.cornerRadiusLimit(for: polygonVertices))
            let current = min(limit, polygon.individualRadii?[index] ?? polygon.cornerRadius)
            let radius = min(limit, max(0, current + Double(change)))
            guard radius != current else { return object }
            polygon.setRadius(radius, at: index)
            edited.polygon = polygon
        }
        return edited.isValid ? edited : object
    }

    func snappingResize(
        _ handle: ShapeHandle, to artboard: CGSize, constrainSize: Bool, retaining previous: CanvasSnap.Result?
    ) -> (object: CanvasObject, snap: CanvasSnap.Result?) {
        guard case .resize(let horizontal, let vertical) = handle else { return (object, nil) }

        let position = viewport.documentPoint(at: self.position(of: handle))
        let targets = CanvasSnap.resizeEdges(near: position, on: artboard, atScale: viewport.scale, retaining: previous)
        guard targets.horizontal != nil || targets.vertical != nil else { return (object, nil) }

        var corrections = [CGPoint.zero]
        let freeCorner = horizontal != .middle && vertical != .middle && !constrainSize
        if freeCorner {
            corrections += [targets.move, CGPoint(x: targets.move.x, y: 0), CGPoint(x: 0, y: targets.move.y)]
        } else {
            // A side handle or a proportional resize has only one direction of travel.
            let local = CGPoint(x: CGFloat(horizontal.rawValue) * object.localFrame.width,
                                y: CGFloat(vertical.rawValue) * object.localFrame.height)
            let transform = object.documentTransform
            let end = local.applying(transform)
            let origin = CGPoint.zero.applying(transform)
            let vector = CGPoint(x: end.x - origin.x, y: end.y - origin.y)
            let length = hypot(vector.x, vector.y)
            guard length > 0 else { return (object, nil) }
            let direction = CGPoint(x: vector.x / length, y: vector.y / length)
            if targets.horizontal != nil, abs(direction.x) > 0.000_001 {
                let distance = targets.move.x / direction.x
                corrections.append(CGPoint(x: direction.x * distance, y: direction.y * distance))
            }
            if targets.vertical != nil, abs(direction.y) > 0.000_001 {
                let distance = targets.move.y / direction.y
                corrections.append(CGPoint(x: direction.x * distance, y: direction.y * distance))
            }
        }

        let tolerance = CanvasSnap.artboardEdgeTolerance * 1.4
        var best = object
        var snap: CanvasSnap.Result?
        var bestCount = 0
        var bestDistance = CGFloat.infinity
        for correction in corrections {
            let distance = hypot(correction.x, correction.y) * viewport.scale
            guard freeCorner || distance <= tolerance else { continue }
            let screenDelta = CGPoint(x: correction.x * viewport.scale, y: correction.y * viewport.scale)
            let candidate = correction == .zero ? object : editing(handle, by: screenDelta, constrainSize: constrainSize)
            let candidateHandles = ShapeHandles(object: candidate, viewport: viewport)
            let actual = viewport.documentPoint(at: candidateHandles.position(of: handle))
            let x = targets.horizontal.flatMap { abs($0.line - actual.x) * viewport.scale < 0.01 ? $0 : nil }
            let y = targets.vertical.flatMap { abs($0.line - actual.y) * viewport.scale < 0.01 ? $0 : nil }
            let count = (x == nil ? 0 : 1) + (y == nil ? 0 : 1)
            if count > 0, count > bestCount || (count == bestCount && distance < bestDistance) {
                best = candidate
                snap = CanvasSnap.Result(move: correction, horizontal: x, vertical: y)
                bestCount = count
                bestDistance = distance
            }
        }
        return (best, snap)
    }

    private func polygonInward(from corner: CGPoint) -> CGPoint {
        let x = polygonCenter.x - corner.x
        let y = polygonCenter.y - corner.y
        let distance = hypot(x, y)
        guard distance > 0 else { return .zero }
        return CGPoint(x: x / distance, y: y / distance)
    }

    private func localPoint(horizontal: ShapeSide, vertical: ShapeSide) -> CGPoint {
        let frame = object.localFrame
        return CGPoint(x: horizontal.coordinate(frame.minX, frame.maxX),
                       y: vertical.coordinate(frame.minY, frame.maxY))
    }

    private func screenPoint(_ local: CGPoint) -> CGPoint {
        viewport.viewPoint(at: local.applying(object.documentTransform))
    }

    private func proportionalSize(
        width: CGFloat, height: CGFloat, horizontal: ShapeSide, vertical: ShapeSide, raster: RasterReference
    ) -> CGSize {
        let crop = raster.crop
        let sourceWidth = CGFloat(raster.width) * CGFloat(1 - crop.left - crop.right)
        let sourceHeight = CGFloat(raster.height) * CGFloat(1 - crop.top - crop.bottom)
        let longSide = max(sourceWidth, sourceHeight)
        let unitWidth = max(0.000_001, sourceWidth / longSide)
        let unitHeight = max(0.000_001, sourceHeight / longSide)

        let requested: CGFloat
        if horizontal == .middle {
            requested = height / unitHeight
        } else if vertical == .middle {
            requested = width / unitWidth
        } else {
            // Use the point on the fixed-ratio diagonal closest to the dragged corner.
            requested = (width * unitWidth + height * unitHeight) / (unitWidth * unitWidth + unitHeight * unitHeight)
        }
        let length = min(1_000_000, max(1 / min(unitWidth, unitHeight), requested))
        return CGSize(width: max(1, length * unitWidth), height: max(1, length * unitHeight))
    }

    private func anchoredAxis(
        _ side: ShapeSide, within range: ClosedRange<CGFloat>, length: CGFloat
    ) -> ClosedRange<CGFloat> {
        switch side {
        case .start: return (range.upperBound - length)...range.upperBound
        case .middle:
            let center = (range.lowerBound + range.upperBound) / 2
            return (center - length / 2)...(center + length / 2)
        case .end: return range.lowerBound...(range.lowerBound + length)
        }
    }

    private func resizedAxis(_ side: ShapeSide, low: CGFloat, high: CGFloat, delta: CGFloat) -> ClosedRange<CGFloat> {
        switch side {
        case .start: min(low + delta, high - 1)...high
        case .middle: low...high
        case .end: low...max(high + delta, low + 1)
        }
    }
}

private extension RectangleCorner {
    var horizontal: ShapeSide {
        switch self {
        case .topLeft, .bottomLeft: .start
        case .topRight, .bottomRight: .end
        }
    }

    var vertical: ShapeSide {
        switch self {
        case .topLeft, .topRight: .start
        case .bottomLeft, .bottomRight: .end
        }
    }
}
