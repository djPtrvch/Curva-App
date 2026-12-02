import CoreGraphics
import CoreText
import Foundation

enum TextRenderer {
    static func draw(_ settings: TextSettings, object: CanvasObject, in context: CGContext) {
        guard !settings.content.isEmpty else { return }
        let frame = object.localFrame
        let textRect = CGRect(origin: .zero, size: frame.size)
        let font = makeFont(settings)
        let paragraph = makeParagraph(settings.alignment)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): (object.style?.customFill?.cgColor ?? object.color.cgColor)
        ]
        let text = NSAttributedString(string: settings.content, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let layout = CTFramesetterCreateFrame(
            framesetter, CFRange(location: 0, length: 0), CGPath(rect: textRect, transform: nil), nil
        )

        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(object.documentTransform)
        context.clip(to: frame)
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        CTFrameDraw(layout, context)
    }

    private static func makeFont(_ settings: TextSettings) -> CTFont {
        let name: String
        switch settings.typeface {
        case .sans: name = "HelveticaNeue"
        case .serif: name = "Georgia"
        case .mono: name = "Menlo-Regular"
        }

        let base = CTFontCreateWithName(name as CFString, CGFloat(settings.size), nil)
        var traits: CTFontSymbolicTraits = []
        if settings.bold { traits.insert(.traitBold) }
        if settings.italic { traits.insert(.traitItalic) }
        guard !traits.isEmpty else { return base }
        return CTFontCreateCopyWithSymbolicTraits(base, 0, nil, traits, traits) ?? base
    }

    private static func makeParagraph(_ alignment: TextParagraphAlignment) -> CTParagraphStyle {
        var value: CTTextAlignment
        switch alignment {
        case .left: value = .left
        case .center: value = .center
        case .right: value = .right
        case .justified: value = .justified
        }

        return withUnsafePointer(to: &value) { pointer in
            var setting = CTParagraphStyleSetting(
                spec: .alignment,
                valueSize: MemoryLayout<CTTextAlignment>.size,
                value: UnsafeRawPointer(pointer)
            )
            return CTParagraphStyleCreate(&setting, 1)
        }
    }
}
