import Foundation

enum RectangleCorner: String, CaseIterable {
    case topLeft = "Top Left"
    case topRight = "Top Right"
    case bottomRight = "Bottom Right"
    case bottomLeft = "Bottom Left"
}

struct CornerRadii: Codable, Equatable, Sendable {
    static let radiusRange = 0.0...500_000.0

    var topLeft: Double
    var topRight: Double
    var bottomRight: Double
    var bottomLeft: Double

    init(uniform radius: Double) {
        topLeft = radius
        topRight = radius
        bottomRight = radius
        bottomLeft = radius
    }

    subscript(corner: RectangleCorner) -> Double {
        get {
            switch corner {
            case .topLeft: topLeft
            case .topRight: topRight
            case .bottomRight: bottomRight
            case .bottomLeft: bottomLeft
            }
        }
        set {
            switch corner {
            case .topLeft: topLeft = newValue
            case .topRight: topRight = newValue
            case .bottomRight: bottomRight = newValue
            case .bottomLeft: bottomLeft = newValue
            }
        }
    }

    var isValid: Bool {
        RectangleCorner.allCases.allSatisfy { self[$0].isFinite && Self.radiusRange.contains(self[$0]) }
    }
}

extension CanvasObject {
    var canRoundCorners: Bool { kind == .rectangle || kind == .roundedRectangle }

    var rectangleRadii: CornerRadii {
        if let uniformCornerRadius { return CornerRadii(uniform: uniformCornerRadius) }
        return cornerRadii ?? CornerRadii(uniform: kind == .roundedRectangle ? min(width, height) / 8 : 0)
    }

    var effectiveCornerRadii: CornerRadii {
        let limit = min(width, height) / 2
        var radii = rectangleRadii
        for corner in RectangleCorner.allCases { radii[corner] = min(limit, radii[corner]) }
        return radii
    }

    mutating func linkRectangleCorners(_ linked: Bool) {
        if linked {
            uniformCornerRadius = rectangleRadii.topLeft
            cornerRadii = nil
        } else if let uniformCornerRadius {
            cornerRadii = CornerRadii(uniform: uniformCornerRadius)
            self.uniformCornerRadius = nil
        }
    }

    mutating func setRectangleRadius(_ radius: Double, at corner: RectangleCorner) {
        if uniformCornerRadius != nil {
            uniformCornerRadius = radius
        } else {
            var radii = rectangleRadii
            radii[corner] = radius
            cornerRadii = radii
        }
    }
}
