import Foundation

enum LayerBlend: String, Codable, CaseIterable, Identifiable, Sendable {
    case normal = "Normal"
    case multiply = "Multiply"
    case screen = "Screen"
    case overlay = "Overlay"
    case darken = "Darken"
    case lighten = "Lighten"
    case colorDodge = "Color Dodge"
    case colorBurn = "Color Burn"
    case softLight = "Soft Light"
    case hardLight = "Hard Light"
    case difference = "Difference"
    case exclusion = "Exclusion"
    case hue = "Hue"
    case saturation = "Saturation"
    case color = "Color"
    case luminosity = "Luminosity"

    var id: Self { self }
}

enum FillMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case solid = "Solid"
    case linear = "Linear gradient"
    case radial = "Radial gradient"
    case angular = "Angular gradient"

    var gradientFill: Bool { self == .linear || self == .radial || self == .angular }
    case none = "None"

    var id: Self { self }
}

struct GradientStop: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var position: Double
    var color: RGBA

    init(id: UUID = UUID(), position: Double, color: RGBA) {
        self.id = id
        self.position = position
        self.color = color
    }
}

struct ShapeGradient: Codable, Equatable, Sendable {
    var first: ObjectColor = .blue
    var middle: ObjectColor = .purple
    var last: ObjectColor = .orange
    var angle = 0.0
    var midpoint = 0.5
    var customFirst: RGBA?
    var customMiddle: RGBA?
    var customLast: RGBA?
    var centerX: Double?
    var centerY: Double?
    var radiusScale: Double?
    var stops: [GradientStop]?

    // Fixed identities keep the implicit endpoints stable until the first edit.
    private static let startID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    private static let endID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2))
    private static let legacyMiddleID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3))

    var resolvedStops: [GradientStop] {
        stops ?? [
            GradientStop(id: Self.startID, position: 0, color: customFirst ?? first.rgba),
            GradientStop(id: Self.endID, position: 1, color: customLast ?? last.rgba)
        ]
    }

    var hasLegacyGradientEdits: Bool {
        first != .blue || middle != .purple || last != .orange || midpoint != 0.5
            || customFirst != nil || customMiddle != nil || customLast != nil
            || angle != 0 || centerX != nil || centerY != nil || radiusScale != nil
    }

    mutating func preserveLegacyStops() {
        guard stops == nil else { return }
        var values = resolvedStops
        values.insert(GradientStop(id: Self.legacyMiddleID, position: midpoint,
                                   color: customMiddle ?? middle.rgba), at: 1)
        stops = values
    }

    mutating func addStop() -> UUID? {
        var values = resolvedStops
        let pairs = zip(values.indices.dropLast(), values.indices.dropFirst())
        guard let (left, right) = pairs.max(by: {
            values[$0.1].position - values[$0.0].position < values[$1.1].position - values[$1.0].position
        }) else { return nil }
        let start = values[left]
        let end = values[right]
        let position = (start.position + end.position) / 2
        guard position > start.position, position < end.position else { return nil }
        let a = start.color
        let b = end.color
        let color = RGBA(red: (a.red + b.red) / 2, green: (a.green + b.green) / 2,
                         blue: (a.blue + b.blue) / 2, alpha: (a.alpha + b.alpha) / 2)
        let stop = GradientStop(position: position, color: color)
        values.insert(stop, at: right)
        stops = values
        return stop.id
    }

    mutating func removeStop(_ id: UUID) {
        var values = resolvedStops
        guard let index = values.firstIndex(where: { $0.id == id }),
              index > 0, index < values.count - 1 else { return }
        values.remove(at: index)
        stops = values
    }

    mutating func setColor(_ color: RGBA, for id: UUID) {
        var values = resolvedStops
        guard color.isValid, let index = values.firstIndex(where: { $0.id == id }),
              values[index].color != color else { return }
        values[index].color = color
        stops = values
    }

    mutating func setPosition(_ position: Double, for id: UUID) {
        var values = resolvedStops
        guard position.isFinite, let index = values.firstIndex(where: { $0.id == id }),
              index > 0, index < values.count - 1 else { return }
        let low = values[index - 1].position
        let high = values[index + 1].position
        let gap = min(0.005, (high - low) / 4)
        let lowerLimit = max(low.nextUp, low + gap)
        let upperLimit = min(high.nextDown, high - gap)
        guard lowerLimit <= upperLimit else { return }
        let clamped = min(upperLimit, max(lowerLimit, position))
        guard clamped != values[index].position else { return }
        values[index].position = clamped
        stops = values
    }

    private var validStops: Bool {
        guard let stops else { return true }
        return stops.count >= 2 && stops.first?.position == 0 && stops.last?.position == 1
            && Set(stops.map(\.id)).count == stops.count
            && stops.allSatisfy { $0.position.isFinite && $0.color.isValid }
            && zip(stops, stops.dropFirst()).allSatisfy { $0.0.position < $0.1.position }
    }

    var isValid: Bool {
        validStops && angle.isFinite && abs(angle) <= 3600 && midpoint.isFinite && (0.01...0.99).contains(midpoint)
            && (radiusScale.map { $0.isFinite && (0.05...4).contains($0) } ?? true)
            && [customFirst, customMiddle, customLast].allSatisfy { $0?.isValid ?? true }
            && [centerX, centerY].allSatisfy { value in
                value.map { $0.isFinite && (0...1).contains($0) } ?? true
            }
    }
}

enum StrokeCap: String, Codable, CaseIterable, Identifiable, Sendable {
    case butt = "Butt"
    case round = "Round"
    case square = "Square"

    var id: Self { self }
}

enum StrokeJoin: String, Codable, CaseIterable, Identifiable, Sendable {
    case miter = "Miter"
    case round = "Round"
    case bevel = "Bevel"

    var id: Self { self }
}

enum StrokePlacement: String, Codable, CaseIterable, Identifiable, Sendable {
    case center = "Center"
    case inside = "Inside"
    case outside = "Outside"

    var id: Self { self }
}

enum StrokeMarker: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "None"
    case butt = "Butt"
    case round = "Round"
    case square = "Square"
    case sharpArrow = "Sharp Arrow"
    case draftingArrow = "Drafting Arrow"
    case dot = "Dot"
    case ring = "Ring"

    var id: Self { self }

    var cap: StrokeCap? {
        switch self {
        case .butt: .butt
        case .round: .round
        case .square: .square
        default: nil
        }
    }

    var decorates: Bool { self != .none && cap == nil }
}

enum BrushProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case uniform = "Uniform"
    case tapered = "Tapered"
    case wedge = "Wedge"
    case calligraphy = "Calligraphy"

    var id: Self { self }
}

struct ShapeStroke: Codable, Equatable, Sendable {
    static let maximumWidth = 10_000.0
    static let maximumDrawingWidth = 400.0
    static let markerScaleRange = 0.25...4.0
    var color: ObjectColor = .graphite
    var width = 0.0
    var dash = 0.0
    var gap = 0.0
    var cap: StrokeCap?
    var join: StrokeJoin?
    var placement: StrokePlacement?
    var customColor: RGBA?
    var startMarker: StrokeMarker?
    var endMarker: StrokeMarker?
    var startMarkerScale: Double?
    var endMarkerScale: Double?
    var profile: BrushProfile?

    var hasMarkers: Bool { startMarker?.decorates == true || endMarker?.decorates == true }

    private var fallbackCap: StrokeCap { cap ?? (profile == .calligraphy ? .butt : .round) }

    var startCap: StrokeCap { startMarker?.decorates == true ? .butt : startMarker?.cap ?? fallbackCap }
    var endCap: StrokeCap { endMarker?.decorates == true ? .butt : endMarker?.cap ?? fallbackCap }

    var needsOutline: Bool { (profile ?? .uniform) != .uniform || startCap != endCap }

    func termination(atStart: Bool) -> StrokeMarker {
        let marker = atStart ? startMarker : endMarker
        if let marker, marker != .none { return marker }
        return StrokeMarker(rawValue: fallbackCap.rawValue) ?? .round
    }

    var isValid: Bool {
        (0...Self.maximumWidth).contains(width)
            && [dash, gap].allSatisfy { $0.isFinite && (0...3_000).contains($0) }
            && ((dash == 0 && gap == 0) || (dash > 0 && gap > 0))
            && (customColor?.isValid ?? true)
            && (startMarkerScale.map { Self.markerScaleRange.contains($0) } ?? true)
            && (endMarkerScale.map { Self.markerScaleRange.contains($0) } ?? true)
    }
}

struct LayerStyle: Codable, Equatable, Sendable {
    var opacity = 1.0
    var blend = LayerBlend.normal
    var fill = FillMode.solid
    var gradient = ShapeGradient()
    var stroke = ShapeStroke()
    var customFill: RGBA?
    var effects: LayerEffects?
    var mask: LayerMask?

    var isValid: Bool {
        opacity.isFinite && (0...1).contains(opacity) && gradient.isValid && stroke.isValid
            && (customFill?.isValid ?? true) && (effects?.isValid ?? true)
    }

    static func fallback(for object: CanvasObject) -> Self {
        if object.isOpenPath {
            let fill: FillMode = object.kind == .line ? .solid : .none
            return Self(fill: fill, stroke: ShapeStroke(color: object.color, width: 8))
        }
        return Self()
    }
}
