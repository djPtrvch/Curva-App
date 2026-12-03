import Foundation

struct ImageAdjustments: Codable, Equatable, Sendable {
    enum Control: String, CaseIterable {
        case brightness = "Brightness"
        case contrast = "Contrast"
        case saturation = "Saturation"
        case exposure = "Exposure"
        case highlights = "Highlights"
        case shadows = "Shadows"
        case temperature = "Temperature"
        case tint = "Tint"
        case vibrance = "Vibrance"
        case sharpness = "Sharpness"

        var range: ClosedRange<Double> {
            switch self {
            case .exposure: -4...4
            case .highlights: -100...0
            case .shadows, .sharpness: 0...100
            default: -100...100
            }
        }
    }

    var bypassed = false
    private var values: [String: Double] = [:]

    subscript(control: Control) -> Double {
        get { values[control.rawValue, default: 0] }
        set {
            guard newValue.isFinite else { return }
            let value = min(control.range.upperBound, max(control.range.lowerBound, newValue))
            values[control.rawValue] = value == 0 ? nil : value
        }
    }

    var isNeutral: Bool { Control.allCases.allSatisfy { self[$0] == 0 } }

    var isValid: Bool {
        Control.allCases.allSatisfy { $0.range.contains(self[$0]) }
    }

    mutating func reset() { values.removeAll() }
}
