import Foundation

enum Typeface: String, Codable, CaseIterable, Identifiable, Sendable {
    case sans = "Sans Serif"
    case serif = "Serif"
    case mono = "Monospace"

    var id: Self { self }
}

enum TextParagraphAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case left = "Left"
    case center = "Center"
    case right = "Right"
    case justified = "Justified"

    var id: Self { self }
}

struct TextSettings: Codable, Equatable, Sendable {
    static let sizeRange = 6.0...3_000.0
    static let letterSpacingRange = -100.0...400.0
    static let lineSpacingRange = 0.0...400.0

    var content = "Title"
    var size = 140.0
    var typeface = Typeface.sans
    var alignment = TextParagraphAlignment.left
    var bold = true
    var italic = false
    var fontFamily: String?
    var fontPostScriptName: String?
    var letterSpacing: Double?
    var lineSpacing: Double?
    var baseline: VectorPath?
    var reversedBaseline: Bool?
    var container: VectorPath?

    var isValid: Bool {
        content.utf16.count <= 4_096 && Self.sizeRange.contains(size)
            && Self.letterSpacingRange.contains(letterSpacing ?? 0)
            && Self.lineSpacingRange.contains(lineSpacing ?? 0)
            && (baseline.map { $0.isValid && !$0.closed } ?? true)
            && (baseline != nil || reversedBaseline != true)
            && (container.map { $0.isValid && $0.closed } ?? true)
            && (baseline == nil || container == nil)
    }
}
