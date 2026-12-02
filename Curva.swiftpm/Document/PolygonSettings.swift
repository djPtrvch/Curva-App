import Foundation

struct PolygonSettings: Codable, Equatable, Sendable {
    static let sideRange = 3...64

    var sides = 5
    var cornerRadius = 0.0
    var individualRadii: [Double]?

    var isValid: Bool {
        guard Self.sideRange.contains(sides), CornerRadii.radiusRange.contains(cornerRadius) else { return false }
        guard let individualRadii else { return true }
        return individualRadii.count == sides && individualRadii.allSatisfy(CornerRadii.radiusRange.contains)
    }

    mutating func setSides(_ count: Int) {
        guard Self.sideRange.contains(count), sides != count else { return }
        if let individualRadii {
            let retained = Array(individualRadii.prefix(count))
            self.individualRadii = retained + Array(repeating: cornerRadius, count: count - retained.count)
        }
        sides = count
    }

    mutating func setRadius(_ radius: Double, at index: Int) {
        guard (0..<sides).contains(index) else { return }
        if individualRadii != nil {
            individualRadii?[index] = radius
        } else {
            cornerRadius = radius
        }
    }

    mutating func linkCorners(_ linked: Bool) {
        if linked {
            cornerRadius = individualRadii?.first ?? cornerRadius
            individualRadii = nil
        } else if individualRadii == nil {
            individualRadii = Array(repeating: cornerRadius, count: sides)
        }
    }
}
