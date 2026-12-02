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
    var content = "Title"
    var size = 140.0
    var typeface = Typeface.sans
    var alignment = TextParagraphAlignment.left
    var bold = true
    var italic = false

    var isValid: Bool {
        content.utf16.count <= 4_096 && size.isFinite && (6...3_000).contains(size)
    }
}
