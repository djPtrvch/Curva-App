import Foundation

struct ImageAdjustments: Codable, Equatable, Sendable {
    enum CurveChannel: String, CaseIterable {
        case rgb, red, green, blue
    }

    struct CurvePoint: Codable, Equatable, Sendable {
        static let minimumSpacing = 0.005
        static let maximumCount = 64
        static let identity = [Self(x: 0, y: 0), Self(x: 1, y: 1)]
        var x: Double
        var y: Double
        var followsCurve: Bool? = nil

        static func valid(_ points: [Self]) -> Bool {
            guard (2...maximumCount).contains(points.count),
                  points.first?.x == 0, points.last?.x == 1,
                  points.first?.followsCurve != true, points.last?.followsCurve != true else { return false }
            return points.allSatisfy { (0...1).contains($0.y) }
                && zip(points, points.dropFirst()).allSatisfy { $0.1.x - $0.0.x >= minimumSpacing - 1e-12 }
        }
    }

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

        case blackPoint = "Black Point"
        case whitePoint = "White Point"
        case gamma = "Gamma"
        case curveRGB25 = "RGB 25%"
        case curveRGB50 = "RGB 50%"
        case curveRGB75 = "RGB 75%"
        case curveRed25 = "Red 25%"
        case curveRed50 = "Red 50%"
        case curveRed75 = "Red 75%"
        case curveGreen25 = "Green 25%"
        case curveGreen50 = "Green 50%"
        case curveGreen75 = "Green 75%"
        case curveBlue25 = "Blue 25%"
        case curveBlue50 = "Blue 50%"
        case curveBlue75 = "Blue 75%"
        case hslRedHue = "Red Hue"
        case hslRedSaturation = "Red Saturation"
        case hslRedLightness = "Red Lightness"
        case hslYellowHue = "Yellow Hue"
        case hslYellowSaturation = "Yellow Saturation"
        case hslYellowLightness = "Yellow Lightness"
        case hslGreenHue = "Green Hue"
        case hslGreenSaturation = "Green Saturation"
        case hslGreenLightness = "Green Lightness"
        case hslCyanHue = "Cyan Hue"
        case hslCyanSaturation = "Cyan Saturation"
        case hslCyanLightness = "Cyan Lightness"
        case hslBlueHue = "Blue Hue"
        case hslBlueSaturation = "Blue Saturation"
        case hslBlueLightness = "Blue Lightness"
        case hslMagentaHue = "Magenta Hue"
        case hslMagentaSaturation = "Magenta Saturation"
        case hslMagentaLightness = "Magenta Lightness"

        var defaultValue: Double {
            switch self {
            case .gamma: 1
            case .curveRGB25, .curveRed25, .curveGreen25, .curveBlue25: 25
            case .curveRGB50, .curveRed50, .curveGreen50, .curveBlue50: 50
            case .curveRGB75, .curveRed75, .curveGreen75, .curveBlue75: 75
            case .whitePoint: 100
            default: 0
            }
        }

        var range: ClosedRange<Double> {
            switch self {
            case .blackPoint: 0...99
            case .whitePoint: 1...100
            case .gamma: 0.1...4
            case .curveRGB25, .curveRGB50, .curveRGB75, .curveRed25, .curveRed50, .curveRed75, .curveGreen25, .curveGreen50, .curveGreen75, .curveBlue25, .curveBlue50, .curveBlue75: 0...100
            case .hslRedHue, .hslYellowHue, .hslGreenHue, .hslCyanHue, .hslBlueHue, .hslMagentaHue: -180...180
            case .exposure: -4...4
            case .highlights: -100...0
            case .shadows, .sharpness: 0...100
            default: -100...100
            }
        }
    }

    static let basicControls: [Control] = [.brightness, .contrast, .saturation, .exposure, .highlights, .shadows, .temperature, .tint, .vibrance, .sharpness]
    static let curvesControls: [[Control]] = [
        [.curveRGB25, .curveRGB50, .curveRGB75],
        [.curveRed25, .curveRed50, .curveRed75],
        [.curveGreen25, .curveGreen50, .curveGreen75],
        [.curveBlue25, .curveBlue50, .curveBlue75]
    ]
    static let hslControls: [[Control]] = [
        [.hslRedHue, .hslRedSaturation, .hslRedLightness],
        [.hslYellowHue, .hslYellowSaturation, .hslYellowLightness],
        [.hslGreenHue, .hslGreenSaturation, .hslGreenLightness],
        [.hslCyanHue, .hslCyanSaturation, .hslCyanLightness],
        [.hslBlueHue, .hslBlueSaturation, .hslBlueLightness],
        [.hslMagentaHue, .hslMagentaSaturation, .hslMagentaLightness]
    ]
    static let levelControls: [Control] = [.blackPoint, .whitePoint, .gamma]

    var bypassed = false
    private var values: [String: Double] = [:]
    private var curves: [String: [CurvePoint]]?

    func curve(_ channel: CurveChannel) -> [CurvePoint] {
        if let points = curves?[channel.rawValue] { return points }
        let legacy = Self.curvesControls[Self.CurveChannel.allCases.firstIndex(of: channel) ?? 0]
        guard !isNeutral(legacy) else { return CurvePoint.identity }
        var points = [CurvePoint.identity[0]]
        for (index, control) in legacy.enumerated() {
            points.append(CurvePoint(x: Double(index + 1) / 4.0, y: self[control] / 100.0))
        }
        points.append(CurvePoint.identity[1])
        return points
    }

    mutating func setCurve(_ points: [CurvePoint], channel: CurveChannel) {
        guard CurvePoint.valid(points) else { return }
        let index = Self.CurveChannel.allCases.firstIndex(of: channel) ?? 0
        reset(Self.curvesControls[index])
        var updated = curves ?? [:]
        updated[channel.rawValue] = points == CurvePoint.identity ? nil : points
        curves = updated.isEmpty ? nil : updated
    }

    var renderingSettings: Self {
        var rendered = self
        for channel in CurveChannel.allCases {
            let points = curve(channel)
            if points != CurvePoint.identity {
                rendered.setCurve(points.filter { $0.followsCurve != true }, channel: channel)
            }
        }
        return rendered
    }

    var hasCurves: Bool {
        CurveChannel.allCases.contains { curve($0) != CurvePoint.identity }
    }

    mutating func resetCurves() {
        reset(Self.curvesControls.flatMap { $0 })
        curves = nil
    }

    subscript(control: Control) -> Double {
        get { values[control.rawValue, default: control.defaultValue] }
        set {
            guard newValue.isFinite else { return }
            var value = min(control.range.upperBound, max(control.range.lowerBound, newValue))
            if control == .blackPoint { value = min(value, self[.whitePoint] - 1) }
            if control == .whitePoint { value = max(value, self[.blackPoint] + 1) }
            values[control.rawValue] = value == control.defaultValue ? nil : value
        }
    }

    func isNeutral(_ controls: [Control]) -> Bool {
        controls.allSatisfy { self[$0] == $0.defaultValue }
    }

    var isNeutral: Bool { curves?.isEmpty != false && isNeutral(Control.allCases) }

    mutating func reset(_ controls: [Control]) {
        for control in controls { values.removeValue(forKey: control.rawValue) }
    }

    var isValid: Bool {
        self[.whitePoint] > self[.blackPoint]
            && Control.allCases.allSatisfy { $0.range.contains(self[$0]) }
            && curves?.allSatisfy { CurveChannel(rawValue: $0.key) != nil && CurvePoint.valid($0.value) } != false
    }

    mutating func reset() {
        values.removeAll()
        curves = nil
    }
}
