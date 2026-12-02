import Foundation

struct RGBA: Codable, Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    static let black = Self(red: 0, green: 0, blue: 0, alpha: 1)

    var isValid: Bool { [red, green, blue, alpha].allSatisfy { $0.isFinite && (0...1).contains($0) } }

    init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init?(hex: String, alpha existingAlpha: Double = 1) {
        var normalized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("#") { normalized.removeFirst() }
        guard normalized.count == 6 || normalized.count == 8,
              normalized.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let value = UInt32(normalized, radix: 16) else { return nil }
        let rgba = normalized.count == 8 ? value : (value << 8)
        red = Double((rgba >> 24) & 255) / 255
        green = Double((rgba >> 16) & 255) / 255
        blue = Double((rgba >> 8) & 255) / 255
        alpha = normalized.count == 8 ? Double(rgba & 255) / 255 : existingAlpha
    }

    var hex: String {
        let channels = [red, green, blue, alpha].map { String(format: "%02X", Int(($0 * 255).rounded())) }
        return "#" + channels.joined()
    }
}

struct LayerEffects: Codable, Equatable, Sendable {
    var blur = 0.0
    var shadow: ShadowStyle?

    var isActive: Bool { blur > 0 || (shadow?.opacity ?? 0) > 0 }
    var isValid: Bool { blur.isFinite && (0...300).contains(blur) && (shadow?.isValid ?? true) }
}

struct ShadowStyle: Codable, Equatable, Sendable {
    var color = RGBA.black
    var opacity = 0.45
    var x = 12.0
    var y = 12.0
    var blur = 20.0

    var isValid: Bool {
        color.isValid && opacity.isFinite && (0...1).contains(opacity)
            && [x, y].allSatisfy { $0.isFinite && (-1_000...1_000).contains($0) }
            && blur.isFinite && (0...300).contains(blur)
    }
}

enum LayerMask: String, Codable, CaseIterable, Identifiable, Sendable {
    case rectangle = "Rectangle"
    case ellipse = "Ellipse"

    var id: Self { self }
}
