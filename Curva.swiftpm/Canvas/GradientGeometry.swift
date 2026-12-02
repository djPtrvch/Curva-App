import CoreGraphics
import Foundation

enum GradientHandle: Equatable {
    case center, direction, stop(UUID)

    static func handles(in gradient: ShapeGradient) -> [Self] {
        [.center, .direction] + gradient.resolvedStops.dropFirst().dropLast().map { .stop($0.id) }
    }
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

    func location(of handle: GradientHandle, mode: FillMode, gradient: ShapeGradient, visualScale: CGFloat) -> CGPoint {
        let factor = CGFloat(gradient.radiusScale ?? 1)
        switch handle {
        case .center:
            if mode == .linear {
                return offset(angle: angle - .pi / 2, by: 18 / visualScale)
            }
            return center
        case .direction:
            if mode == .linear { return offset(angle: angle, by: distance * factor) }
            if mode == .radial { return offset(angle: 0, by: radius * factor) }
            return offset(angle: angle, by: min(frame.width, frame.height) * 0.43)
        case .stop(let id):
            let position = CGFloat(gradient.resolvedStops.first { $0.id == id }?.position ?? 0)
            if mode == .linear { return offset(angle: angle, by: distance * factor * (2 * position - 1)) }
            if mode == .radial { return offset(angle: 0, by: radius * factor * position) }
            return offset(angle: angle + position * 2 * .pi, by: min(frame.width, frame.height) * 0.43)
        }
    }

    func editing(_ handle: GradientHandle, to local: CGPoint, mode: FillMode, original: ShapeGradient) -> ShapeGradient {
        var edited = original
        let dx = local.x - center.x
        let dy = local.y - center.y
        let factor = CGFloat(original.radiusScale ?? 1)
        switch handle {
        case .center:
            edited.centerX = Double(min(1, max(0, (local.x - frame.minX) / frame.width)))
            edited.centerY = Double(min(1, max(0, (local.y - frame.minY) / frame.height)))
        case .direction:
            let length = hypot(dx, dy)
            if mode == .radial {
                edited.radiusScale = Double(min(4, max(0.05, dx / radius)))
            } else if length > 0.01 {
                let nextAngle = atan2(dy, dx)
                edited.angle = Double(nextAngle * 180 / .pi)
                if mode == .linear {
                    let projection = abs(cos(nextAngle)) * frame.width / 2 + abs(sin(nextAngle)) * frame.height / 2
                    edited.radiusScale = Double(min(4, max(0.05, length / projection)))
                }
            }
        case .stop(let id):
            let fraction: CGFloat
            if mode == .linear {
                fraction = ((dx * cos(angle) + dy * sin(angle)) / (distance * factor) + 1) / 2
            } else if mode == .radial {
                fraction = dx / (radius * factor)
            } else {
                let turn = (atan2(dy, dx) - angle) / (2 * .pi)
                let startPosition = CGFloat(original.resolvedStops.first { $0.id == id }?.position ?? 0)
                fraction = turn + (startPosition - turn).rounded()
            }
            edited.setPosition(Double(fraction), for: id)
        }
        return edited
    }

    private func offset(angle: CGFloat, by length: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
    }
}
