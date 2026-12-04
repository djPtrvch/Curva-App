import CoreGraphics
import Foundation

enum GradientHandle: Equatable {
    case center, direction
}

struct GradientGeometry {
    let frame: CGRect
    let center: CGPoint
    let angle: CGFloat
    let radius: CGFloat
    let distance: CGFloat

    init(frame: CGRect, value: ShapeGradient) {
        self.frame = frame
        center = CGPoint(x: frame.minX + CGFloat(value.centerX ?? 0.5) * frame.width,
                         y: frame.minY + CGFloat(value.centerY ?? 0.5) * frame.height)
        angle = CGFloat(value.angle) * .pi / 180
        let x = max(center.x - frame.minX, frame.maxX - center.x)
        let y = max(center.y - frame.minY, frame.maxY - center.y)
        radius = hypot(x, y)
        distance = abs(cos(angle)) * frame.width / 2 + abs(sin(angle)) * frame.height / 2
    }

    func location(of handle: GradientHandle, mode: FillMode, gradient: ShapeGradient) -> CGPoint {
        let factor = CGFloat(gradient.radiusScale ?? 1)
        switch handle {
        case .center: return center
        case .direction:
            return mode == .radial ? offset(angle: 0, by: radius * factor * CGFloat(gradient.radialAspect ?? 1))
                : offset(angle: angle, by: distance * factor)
        }
    }

    func vectorStart(mode: FillMode, gradient: ShapeGradient) -> CGPoint {
        guard mode == .linear else { return center }
        return offset(angle: angle + .pi, by: distance * CGFloat(gradient.radiusScale ?? 1))
    }

    func editing(_ handle: GradientHandle, to local: CGPoint, mode: FillMode, original: ShapeGradient) -> ShapeGradient {
        var edited = original
        let dx = local.x - center.x
        let dy = local.y - center.y
        switch handle {
        case .center:
            edited.centerX = Double(min(1, max(0, (local.x - frame.minX) / frame.width)))
            edited.centerY = Double(min(1, max(0, (local.y - frame.minY) / frame.height)))
        case .direction:
            let length = hypot(dx, dy)
            let minScale = CGFloat(ShapeGradient.scaleRange.lowerBound)
            let maxScale = CGFloat(ShapeGradient.scaleRange.upperBound)
            if mode == .radial {
                edited.radiusScale = Double(min(maxScale, max(minScale, dx / (radius * CGFloat(original.radialAspect ?? 1)))))
            } else if length > 0.01 {
                let nextAngle = atan2(dy, dx)
                edited.angle = Double(nextAngle * 180 / .pi)
                if mode == .linear {
                    let projection = abs(cos(nextAngle)) * frame.width / 2 + abs(sin(nextAngle)) * frame.height / 2
                    edited.radiusScale = Double(min(maxScale, max(minScale, length / projection)))
                }
            }
        }
        return edited
    }

    private func offset(angle: CGFloat, by length: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
    }
}

struct GradientVectorGrips {
    let start: CGPoint
    let center: CGPoint
    let end: CGPoint
    let centerOffset: CGFloat
    let endOffset: CGFloat

    init(
        start: CGPoint, center: CGPoint, end: CGPoint, avoiding occupied: [CGPoint],
        dragging: (handle: GradientHandle, offset: CGFloat)? = nil
    ) {
        let dx = end.x - center.x
        let dy = end.y - center.y
        let length = hypot(dx, dy)
        guard length > 0 else {
            self.start = start
            self.center = center
            self.end = end
            centerOffset = 0
            endOffset = 0
            return
        }

        let unitX = dx / length
        let unitY = dy / length
        func point(at distance: CGFloat) -> CGPoint {
            CGPoint(x: center.x + unitX * distance, y: center.y + unitY * distance)
        }

        let clearance: CGFloat = 26
        let blocked: [ClosedRange<CGFloat>] = occupied.compactMap { grip in
            let x = grip.x - center.x
            let y = grip.y - center.y
            let along = x * unitX + y * unitY
            let across = x * unitY - y * unitX
            guard abs(across) < clearance else { return nil }
            let reach = sqrt(clearance * clearance - across * across)
            return (along - reach)...(along + reach)
        }

        func clearPosition(near desired: CGFloat, atLeast minimum: CGFloat = -.infinity) -> CGFloat {
            let edges = blocked.flatMap { [$0.lowerBound, $0.upperBound] }
            let candidates = [max(minimum, desired)] + edges
            return candidates.filter { candidate in
                candidate >= minimum && !blocked.contains {
                    $0.lowerBound < candidate && candidate < $0.upperBound
                }
            }.min { abs($0 - desired) < abs($1 - desired) } ?? desired
        }

        let centerPosition = dragging?.handle == .center ? (dragging?.offset ?? 0) : clearPosition(near: 0)
        let endPosition: CGFloat
        if let dragging, dragging.handle == .direction {
            endPosition = max(centerPosition + 1, length + dragging.offset)
        } else {
            endPosition = clearPosition(near: length, atLeast: centerPosition + clearance)
        }
        centerOffset = centerPosition
        endOffset = endPosition - length
        let startPosition = (start.x - center.x) * unitX + (start.y - center.y) * unitY
        self.start = point(at: start == center ? centerPosition : min(startPosition, centerPosition))
        self.center = point(at: centerPosition)
        self.end = point(at: endPosition)
    }
}
