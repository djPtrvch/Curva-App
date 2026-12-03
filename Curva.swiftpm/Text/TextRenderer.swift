import CoreGraphics
import CoreText
import Foundation

enum TextRenderer {
    static func fittedFrame(for object: CanvasObject) -> CanvasObject? {
        guard let settings = object.text, settings.baseline == nil, settings.container == nil,
              !settings.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let frame = object.localFrame
        let text = attributedText(settings, object: object)
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let fullRange = CFRange(location: 0, length: 0)
        let constraints = CGSize(width: frame.width, height: CGFloat.greatestFiniteMagnitude)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, fullRange, nil, constraints, nil)
        guard suggested.width.isFinite, suggested.height.isFinite, suggested.height > 0 else { return nil }
        let fittedHeight = ceil(suggested.height) + 1
        guard fittedHeight <= 1_000_000 else { return nil }

        func lines(atWidth width: CGFloat) -> [CTLine]? {
            let rect = CGRect(x: 0, y: 0, width: width, height: fittedHeight)
            let layout = CTFramesetterCreateFrame(framesetter, fullRange, CGPath(rect: rect, transform: nil), nil)
            guard CTFrameGetVisibleStringRange(layout).length == text.length,
                  let lines = CTFrameGetLines(layout) as? [CTLine], !lines.isEmpty else { return nil }
            return lines
        }

        func ranges(of lines: [CTLine]) -> [Range<Int>] {
            lines.map { line in
                let range = CTLineGetStringRange(line)
                return range.location..<(range.location + range.length)
            }
        }

        guard let originalLines = lines(atWidth: frame.width) else { return nil }
        let overhang = originalLines.reduce(CGFloat.zero) { maximum, line in
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard !ink.isNull, !ink.isEmpty else { return maximum }
            let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            return max(maximum, -ink.minX, ink.maxX - advance)
        }
        let proposedWidth = min(frame.width, ceil(suggested.width + 2 * overhang) + 1)
        let proposedLines = lines(atWidth: proposedWidth)
        let keepWidth = (settings.alignment == .justified && originalLines.count > 1)
            || proposedLines.map { ranges(of: $0) } != ranges(of: originalLines)
        let width = keepWidth ? frame.width : proposedWidth
        return resizingFrame(of: object, width: width, height: fittedHeight, alignment: settings.alignment)
    }

    static func expandedFrame(for object: CanvasObject, from previousSize: Double) -> CanvasObject? {
        guard let settings = object.text, settings.baseline == nil, settings.container == nil,
              settings.size > previousSize, previousSize > 0,
              !settings.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let frame = object.localFrame
        let text = attributedText(settings, object: object)
        let layout = makeFrame(text, frame: frame, container: nil)
        let lines = CTFrameGetLines(layout) as? [CTLine] ?? []
        let runsPastWidth = lines.contains {
            CTLineGetTypographicBounds($0, nil, nil, nil) > Double(frame.width) + 0.01
        }
        guard CTFrameGetVisibleStringRange(layout).length < text.length || runsPastWidth else { return nil }

        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let range = CFRange(location: 0, length: 0)
        let limit: CGFloat = 1_000_000
        let maxSize = CGSize(width: limit, height: limit)
        let natural = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, range, nil, maxSize, nil)
        let ratio = CGFloat(settings.size / previousSize)
        let preferredWidth = max(frame.width * ratio, CGFloat(settings.size) * 2)
        let width = max(frame.width, min(limit, ceil(min(natural.width, preferredWidth)) + 1))
        let constraints = CGSize(width: width, height: limit)
        let needed = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, range, nil, constraints, nil)
        guard needed.height.isFinite, needed.height > 0 else { return nil }
        let height = max(frame.height, min(limit, ceil(needed.height) + 1))
        return resizingFrame(of: object, width: width, height: height, alignment: settings.alignment)
    }

    private static func resizingFrame(
        of object: CanvasObject, width: CGFloat, height: CGFloat, alignment: TextParagraphAlignment
    ) -> CanvasObject? {
        let frame = object.localFrame
        guard abs(width - frame.width) > 0.001 || abs(height - frame.height) > 0.001 else { return nil }
        let shift: CGFloat
        switch alignment {
        case .left, .justified: shift = 0
        case .center: shift = (frame.width - width) / 2
        case .right: shift = frame.width - width
        }
        let center = CGPoint(x: frame.minX + shift + width / 2, y: frame.minY + height / 2)
            .applying(object.documentTransform)

        var fitted = object
        fitted.width = Double(width)
        fitted.height = Double(height)
        fitted.x = Double(center.x) - fitted.width / 2
        fitted.y = Double(center.y) - fitted.height / 2
        return fitted.isValid && fitted != object ? fitted : nil
    }

    static func draw(_ settings: TextSettings, object: CanvasObject, in context: CGContext) {
        guard !settings.content.isEmpty else { return }
        let frame = object.localFrame
        let text = attributedText(settings, object: object)
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(object.documentTransform)
        context.clip(to: frame)
        context.textMatrix = .identity

        if let baseline = settings.baseline {
            let curve = TextCurve(path: baseline.path(in: frame), reversed: settings.reversedBaseline == true)
            forEachCurveGlyph(in: text, alignment: settings.alignment, curve: curve) { run, index, _, transform, x in
                context.saveGState()
                context.concatenate(transform)
                context.textPosition = CGPoint(x: x, y: 0)
                CTRunDraw(run, context, CFRange(location: index, length: 1))
                context.restoreGState()
            }
            return
        }

        let layout = makeFrame(text, frame: frame, container: settings.container)
        if let container = settings.container {
            context.addPath(container.path(in: frame))
            context.clip(using: .evenOdd)
        }
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        CTFrameDraw(layout, context)
    }

    private static func attributedText(_ settings: TextSettings, object: CanvasObject) -> NSAttributedString {
        let font = makeFont(settings)
        let paragraph = makeParagraph(settings)
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): (object.style?.customFill?.cgColor ?? object.color.cgColor)
        ]
        if let spacing = settings.letterSpacing, spacing != 0 {
            attributes[NSAttributedString.Key(kCTKernAttributeName as String)] = NSNumber(value: spacing)
        }
        let content = settings.baseline == nil ? settings.content
            : settings.content.components(separatedBy: .newlines).joined(separator: " ")
        return NSAttributedString(string: content, attributes: attributes)
    }

    private static func makeFrame(_ text: NSAttributedString, frame: CGRect, container: VectorPath?) -> CTFrame {
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let layoutPath: CGPath
        let frameAttributes: CFDictionary?
        if let container {
            let path = container.path(in: frame)
            let flipped = CGMutablePath()
            let transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -frame.minX, ty: frame.maxY)
            flipped.addPath(path, transform: transform)
            layoutPath = flipped
            frameAttributes = [
                kCTFramePathFillRuleAttributeName as String: NSNumber(value: CTFramePathFillRule.evenOdd.rawValue)
            ] as CFDictionary
        } else {
            layoutPath = CGPath(rect: CGRect(origin: .zero, size: frame.size), transform: nil)
            frameAttributes = nil
        }
        return CTFramesetterCreateFrame(
            framesetter, CFRange(location: 0, length: 0), layoutPath, frameAttributes
        )
    }

    private static func forEachCurveGlyph(
        in text: NSAttributedString, alignment: TextParagraphAlignment, curve: TextCurve,
        visit: (CTRun, Int, CGPoint, CGAffineTransform, CGFloat) throws -> Void
    ) rethrows {
        guard curve.length > 0 else { return }
        var line = CTLineCreateWithAttributedString(text as CFAttributedString)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let remaining = max(0, curve.length - width)
        let offset: CGFloat
        switch alignment {
        case .left: offset = 0
        case .center: offset = remaining / 2
        case .right: offset = remaining
        case .justified:
            offset = 0
            if remaining > 0, let justified = CTLineCreateJustifiedLine(line, 1, Double(curve.length)) {
                line = justified
            }
        }

        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return }
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let range = CFRange(location: 0, length: count)
            var positions = Array(repeating: CGPoint.zero, count: count)
            var advances = Array(repeating: CGSize.zero, count: count)
            CTRunGetPositions(run, range, &positions)
            CTRunGetAdvances(run, range, &advances)
            for index in 0..<count {
                let origin = positions[index].x
                let advance = advances[index].width
                let start = offset + origin
                let center = start + advance / 2
                guard max(start, start + advance) <= curve.length + 0.0001,
                      let placement = curve.position(at: center) else { continue }

                let transform = CGAffineTransform(translationX: placement.point.x, y: placement.point.y)
                    .rotated(by: placement.angle)
                    .scaledBy(x: 1, y: -1)
                try visit(run, index, positions[index], transform, -origin - advance / 2)
            }
        }
    }

    struct GlyphInk {
        let path: CGPath
        fileprivate let nativeGlyphs: [NativeGlyph]

        func drawNativeGlyphs(in context: CGContext) {
            for glyph in nativeGlyphs {
                context.saveGState()
                context.concatenate(glyph.transform)
                context.textMatrix = .identity
                context.textPosition = glyph.origin
                CTRunDraw(glyph.run, context, glyph.range)
                context.restoreGState()
            }
        }
    }

    fileprivate struct NativeGlyph {
        let run: CTRun
        let range: CFRange
        let transform: CGAffineTransform
        let origin: CGPoint
    }

    static func glyphInk(_ settings: TextSettings, object: CanvasObject) -> GlyphInk {
        let frame = object.localFrame
        let text = attributedText(settings, object: object)
        let glyphs = CGMutablePath()
        var native: [NativeGlyph] = []

        func collect(_ run: CTRun, range: CFRange, localTransform: CGAffineTransform, origin: CGPoint = .zero) {
            let transform = localTransform.concatenating(object.documentTransform)
            appendGlyphs(run, range: range, transform: transform, origin: origin, to: glyphs, native: &native)
        }

        if let baseline = settings.baseline {
            let curve = TextCurve(path: baseline.path(in: frame), reversed: settings.reversedBaseline == true)
            forEachCurveGlyph(in: text, alignment: settings.alignment, curve: curve) { run, index, _, transform, x in
                collect(run, range: CFRange(location: index, length: 1), localTransform: transform,
                        origin: CGPoint(x: x, y: 0))
            }
        } else {
            let layout = makeFrame(text, frame: frame, container: settings.container)
            let lines = CTFrameGetLines(layout) as? [CTLine] ?? []
            let layoutBounds = CTFrameGetPath(layout).boundingBoxOfPath
            var origins = Array(repeating: CGPoint.zero, count: lines.count)
            if !origins.isEmpty {
                CTFrameGetLineOrigins(layout, CFRange(location: 0, length: 0), &origins)
            }
            let transform = CGAffineTransform(translationX: frame.minX, y: frame.maxY).scaledBy(x: 1, y: -1)
            for (line, origin) in zip(lines, origins) {
                let baseline = transform.translatedBy(x: layoutBounds.minX + origin.x, y: layoutBounds.minY + origin.y)
                guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
                for run in runs {
                    collect(run, range: CFRange(location: 0, length: CTRunGetGlyphCount(run)), localTransform: baseline)
                }
            }
        }

        return GlyphInk(path: glyphs, nativeGlyphs: native)
    }

    static func outline(_ settings: TextSettings, object: CanvasObject) throws -> CGPath {
        let glyphs = glyphInk(settings, object: object)
        guard glyphs.nativeGlyphs.isEmpty else { throw TextOutlineError.unavailableGlyph }
        guard !glyphs.path.isEmpty else { throw TextOutlineError.empty }

        let frame = object.localFrame
        var transform = object.documentTransform
        var ink = glyphs.path
        let clip = CGPath(rect: frame, transform: &transform)
        if !frame.applying(transform).contains(ink.boundingBoxOfPath)
            || object.rotation != 0 {
            ink = ink.intersection(clip, using: .winding)
        }
        if let container = settings.container {
            let path = container.path(in: frame).normalized(using: .evenOdd)
            if let clip = path.copy(using: &transform) {
                ink = ink.intersection(clip, using: .winding)
            }
        }
        if object.style?.mask == .ellipse {
            ink = ink.intersection(CGPath(ellipseIn: frame, transform: &transform), using: .winding)
        }
        guard !ink.isEmpty else { throw TextOutlineError.empty }
        return ink
    }

    private static func appendGlyphs(
        _ run: CTRun, range: CFRange, transform: CGAffineTransform, origin: CGPoint,
        to outline: CGMutablePath, native: inout [NativeGlyph]
    ) {
        guard range.length > 0 else { return }
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let fontAttribute = attributes[kCTFontAttributeName] else {
            native.append(NativeGlyph(run: run, range: range, transform: transform, origin: origin))
            return
        }
        let font = fontAttribute as! CTFont
        if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
            native.append(NativeGlyph(run: run, range: range, transform: transform, origin: origin))
            return
        }

        var glyphs = Array(repeating: CGGlyph.zero, count: range.length)
        var positions = Array(repeating: CGPoint.zero, count: range.length)
        CTRunGetGlyphs(run, range, &glyphs)
        CTRunGetPositions(run, range, &positions)
        var matrix = CTRunGetTextMatrix(run)
        for index in glyphs.indices {
            var glyph = glyphs[index]
            if glyph != 0, let path = CTFontCreatePathForGlyph(font, glyph, &matrix), !path.isEmpty {
                let position = positions[index]
                outline.addPath(path, transform: transform.translatedBy(x: origin.x + position.x, y: origin.y + position.y))
            } else if glyph == 0 || !CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, nil, 1).isEmpty {
                let one = CFRange(location: range.location + index, length: 1)
                native.append(NativeGlyph(run: run, range: one, transform: transform, origin: origin))
            }
        }
    }

    private static func makeFont(_ settings: TextSettings) -> CTFont {
        let name: String
        switch settings.typeface {
        case .sans: name = "HelveticaNeue"
        case .serif: name = "Georgia"
        case .mono: name = "Menlo-Regular"
        }

        let size = CGFloat(settings.size)
        let base = namedFont(settings.fontPostScriptName, size: size)
            ?? systemFont(family: settings.fontFamily, size: size)
            ?? CTFontCreateWithName(name as CFString, size, nil)
        var traits: CTFontSymbolicTraits = []
        if settings.bold { traits.insert(.traitBold) }
        if settings.italic { traits.insert(.traitItalic) }
        let mask: CTFontSymbolicTraits = [.traitBold, .traitItalic]
        guard CTFontGetSymbolicTraits(base).intersection(mask) != traits else { return base }
        return CTFontCreateCopyWithSymbolicTraits(base, 0, nil, traits, mask) ?? base
    }

    private static func namedFont(_ name: String?, size: CGFloat) -> CTFont? {
        guard let name else { return nil }
        let font = CTFontCreateWithName(name as CFString, size, nil)
        return (CTFontCopyPostScriptName(font) as String) == name ? font : nil
    }

    private static func systemFont(family: String?, size: CGFloat) -> CTFont? {
        guard let family else { return nil }
        let attributes = [kCTFontFamilyNameAttribute as String: family]
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        return (CTFontCopyFamilyName(font) as String) == family ? font : nil
    }

    private static func makeParagraph(_ settings: TextSettings) -> CTParagraphStyle {
        var value: CTTextAlignment
        switch settings.alignment {
        case .left: value = .left
        case .center: value = .center
        case .right: value = .right
        case .justified: value = .justified
        }

        var spacing = CGFloat(settings.lineSpacing ?? 0)
        return withUnsafePointer(to: &value) { alignment in
            withUnsafePointer(to: &spacing) { lineSpacing in
                let attributes = [
                    CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size,
                                            value: UnsafeRawPointer(alignment)),
                    CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size,
                                            value: UnsafeRawPointer(lineSpacing))
                ]
                return CTParagraphStyleCreate(attributes, attributes.count)
            }
        }
    }
}
