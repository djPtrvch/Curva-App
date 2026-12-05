import CoreGraphics
import Foundation

struct RasterLayerMask: Codable, Equatable, Sendable {
    enum Shape: String, Codable, Sendable {
        case linear = "Linear"
        case horizontal = "Horizontal"
        case vertical = "Vertical"
        case radial = "Radial"
        case lasso = "Lasso"
        case foreground = "Foreground"
        case wand = "Magic Wand"
    }

    var shape: Shape
    var position = 50.0
    var feather = 35.0
    var inverted = false
    var bypassed = false
    var angle: Double?
    var centerX: Double?
    var centerY: Double?
    var radialAspect: Double?
    var lasso: RasterLasso?
    var edgeInset: Int?
    var locallyCorrected: Bool?
    var brushStrokes: [MaskBrushStroke]?
    var foregroundPNG: Data?
    var wand: RasterWandRegion?

    var editable: Self {
        guard shape != .radial, shape != .lasso, shape != .wand, shape != .foreground else { return self }
        var result = self
        let direction = angle ?? (shape == .vertical ? 90 : 0)
        result.shape = .linear
        result.angle = direction
        if inverted {
            result.angle = direction > 0 ? direction - 180 : direction + 180
            result.position = 100 - position
            result.inverted = false
        }
        return result
    }

    var isValid: Bool {
        (shape == .lasso ? lasso?.isValid == true : lasso == nil)
            && (brushStrokes?.allSatisfy { stroke in
                shape == .foreground && (1...512).contains(stroke.size) && !stroke.points.isEmpty
                    && stroke.points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }
            } ?? true)
            && (-6...6).contains(edgeInset ?? 0)
            && (shape == .foreground ? foregroundPNG?.isEmpty == false : foregroundPNG == nil)
            && (shape == .wand ? wand?.isValid == true : wand == nil)
            && (0...100).contains(position) && (0...100).contains(feather)
            && (-180...180).contains(angle ?? 0)
            && RadialAspect.range.contains(radialAspect ?? 1)
            && (0...1).contains(centerX ?? 0.5) && (0...1).contains(centerY ?? 0.5)
    }
}

struct RasterMaskGeometry {
    let mask: RasterLayerMask
    let origin: CGPoint
    let axis: CGVector
    let extent: CGFloat
    let aspect: CGFloat

    init(mask: RasterLayerMask) {
        self.mask = mask
        aspect = CGFloat(mask.radialAspect ?? 1)
        let radians = CGFloat(mask.angle ?? (mask.shape == .vertical ? 90 : 0)) * .pi / 180
        axis = CGVector(dx: cos(radians), dy: sin(radians))
        if mask.shape == .radial {
            let x = CGFloat(mask.centerX ?? 0.5)
            let y = CGFloat(mask.centerY ?? 0.5)
            origin = CGPoint(x: x, y: y)
            extent = hypot(max(x, 1 - x) / aspect, max(y, 1 - y))
        } else {
            origin = CGPoint(x: 0.5, y: 0.5)
            extent = abs(axis.dx) + abs(axis.dy)
        }
    }

    func distance(to point: CGPoint) -> Double {
        let x = point.x - origin.x
        let y = point.y - origin.y
        if mask.shape == .radial { return Double(hypot(x / aspect, y) / extent) }
        return 0.5 + Double((x * axis.dx + y * axis.dy) / extent)
    }

    var center: CGPoint {
        guard mask.shape != .radial else { return origin }
        let offset = CGFloat(mask.position / 100 - 0.5) * extent
        return CGPoint(x: origin.x + offset * axis.dx, y: origin.y + offset * axis.dy)
    }

    var end: CGPoint {
        if mask.shape == .radial {
            let direction: CGFloat = mask.inverted ? -1 : 1
            return CGPoint(x: center.x + direction * CGFloat(mask.position / 100) * extent * aspect, y: center.y)
        }
        let length = extent * CGFloat(0.08 + 0.26 * mask.feather / 100)
        return CGPoint(x: center.x + axis.dx * length, y: center.y + axis.dy * length)
    }

    func movingCenter(to point: CGPoint) -> RasterLayerMask {
        var edited = mask
        if mask.shape == .radial {
            edited.centerX = unit(Double(point.x))
            edited.centerY = unit(Double(point.y))
        } else {
            edited.position = unit(distance(to: point)) * 100
        }
        return edited
    }

    func movingEnd(to point: CGPoint) -> RasterLayerMask {
        var edited = mask
        if mask.shape == .radial {
            let radialOffset = point.x - center.x
            if abs(radialOffset) > 0.001 { edited.inverted = radialOffset < 0 }
            edited.position = unit(Double(abs(radialOffset) / (extent * aspect))) * 100
            let change = Double((center.y - point.y) / extent)
            edited.feather = unit(mask.feather / 100 + change) * 100
            return edited
        }
        let x = point.x - center.x
        let y = point.y - center.y
        let length = hypot(x, y)
        guard length > 0.0001 else { return edited }
        edited.angle = Double(atan2(y, x) * 180 / .pi)
        let rotated = RasterMaskGeometry(mask: edited)
        edited.position = unit(rotated.distance(to: center)) * 100
        edited.feather = unit((Double(length / rotated.extent) - 0.08) / 0.26) * 100
        return edited
    }

    private func unit(_ value: Double) -> Double { min(1, max(0, value)) }
}
