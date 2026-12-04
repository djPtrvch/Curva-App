import Foundation

enum InspectorInteraction: Hashable {
    case imageAdjustment(ImageAdjustments.Control)
    case imageCurve
    case rasterMaskHandle
    case transform, shapeGeometry, text, appearanceField, appearanceColor, opacity, gradientStop, gradientStopColor, gradientHandle, effectSlider
}

enum InspectorNumber {
    static func parse(_ input: String) -> Double? {
        guard let number = Double(input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        return number
    }

    static func limitedInput(_ input: String, fractionDigits: Int = 1) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        var separating = false
        var digits = 0

        for (index, character) in trimmed.enumerated() {
            switch character {
            case "+", "-":
                guard index == 0 else { return nil }
                result.append(character)
            case ".", ",":
                guard !separating, fractionDigits > 0 else { return nil }
                separating = true
                result.append(character)
            case "0"..."9":
                if separating {
                    guard digits < fractionDigits else { continue }
                    digits += 1
                }
                result.append(character)
            default:
                return nil
            }
        }
        return result
    }

    static func scrubbed(_ value: Double, in range: ClosedRange<Double>, fractionDigits: Int) -> String {
        let factor = fractionDigits == 0 ? 1.0 : 10.0
        let rounded = (value * factor).rounded() / factor
        let clamped = min(range.upperBound, max(range.lowerBound, rounded))
        return display(String(clamped), fractionDigits: fractionDigits)
    }

    static func display(_ input: String, fractionDigits: Int = 1) -> String {
        if limitedInput(input, fractionDigits: fractionDigits) == input { return input }
        guard let value = parse(input) else { return input }
        let format = FloatingPointFormatStyle<Double>()
            .locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never)
            .precision(.fractionLength(0...fractionDigits))
        return value.formatted(format)
    }
}

struct LiveLayerEdit {
    let updateID = UUID()
    let artboardID: UUID
    let object: CanvasObject

    func previewing(_ board: Artboard) -> Artboard {
        guard board.id == artboardID, let index = board.objects.firstIndex(where: { $0.id == object.id }) else {
            return board
        }
        var result = board
        result.objects[index] = object
        return result
    }

    func applied(to document: ProjectDocument) -> ProjectDocument? {
        guard let index = document.artboards.firstIndex(where: { $0.id == artboardID }) else { return nil }
        let board = previewing(document.artboards[index])
        guard board != document.artboards[index] else { return nil }
        var result = document
        result.artboards[index] = board
        return result
    }
}
