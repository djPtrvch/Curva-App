import CoreGraphics
import Foundation

enum RadialAspect {
    static let range = 0.01...100.0

    static func editing(_ original: Double, by delta: CGPoint, relativeTo radius: CGFloat,
                        circle: Double = 1) -> Double {
        let span = max(radius, 1)
        let movement = Double((delta.x - delta.y) / span)
        let logarithm = log(original) + movement
        let ratio = min(range.upperBound, max(range.lowerBound, exp(logarithm)))
        if range.contains(circle), abs(log(ratio / circle)) < 0.045 { return circle }
        return ratio
    }
}
