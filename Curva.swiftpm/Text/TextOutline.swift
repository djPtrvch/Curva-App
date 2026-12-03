import CoreGraphics
import Foundation

enum TextOutlineError: LocalizedError {
    case empty
    case unavailableGlyph
    case tooComplex

    var errorDescription: String? {
        switch self {
        case .empty: "There is no visible text to convert."
        case .unavailableGlyph: "This text contains a glyph without a vector outline, such as a color emoji."
        case .tooComplex: "The result exceeds Curva’s editable path limits."
        }
    }
}

extension CanvasObject {
    func outlinedText() throws -> Self {
        guard let text, !text.content.isEmpty else { throw TextOutlineError.empty }
        let outline = try TextRenderer.outline(text, object: self)
        var result = self
        result.text = nil
        var appearance = style ?? .fallback(for: self)
        appearance.mask = nil
        result.style = appearance

        if appearance.fill != .solid || appearance.stroke.width > 0 {
            var inverse = documentTransform.inverted()
            guard let local = outline.copy(using: &inverse),
                  let vector = VectorPath(converting: local, in: localFrame), vector.closed,
                  let path = result.replacingGeometry(with: vector) else { throw TextOutlineError.tooComplex }
            return path
        }

        guard let contours = VectorPath.readContours(outline), contours.allSatisfy(\.closed),
              let fitted = VectorPath.fit(contours: contours.map(\.nodes), closed: true) else {
            throw TextOutlineError.tooComplex
        }

        result.x = Double(fitted.frame.minX)
        result.y = Double(fitted.frame.minY)
        result.width = Double(fitted.frame.width)
        result.height = Double(fitted.frame.height)
        result.rotation = 0
        result.flippedHorizontally = false
        result.flippedVertically = false

        guard let path = result.replacingGeometry(with: fitted.path) else { throw TextOutlineError.tooComplex }
        return path
    }
}
