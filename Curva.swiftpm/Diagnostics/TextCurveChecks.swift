import CoreGraphics
import Foundation

enum TextCurveChecks {
    static func growTextFrame() -> ProbeResult {
        let name = "Text frame grows with font size"
        var object = CanvasObject(kind: .text, x: 120, y: 180, width: 100, height: 45)
        object.rotation = 32
        object.text = TextSettings(content: "Curva🙂", size: 96, alignment: .right)
        guard let expanded = TextRenderer.expandedFrame(for: object, from: 24),
              expanded.width > object.width, expanded.height > object.height,
              expanded.text == object.text, expanded.isValid else {
            return ProbeResult(name, false, "Large text did not grow the frame in both dimensions.")
        }
        func topRight(_ layer: CanvasObject) -> CGPoint {
            let frame = layer.localFrame
            return CGPoint(x: frame.maxX, y: frame.minY).applying(layer.documentTransform)
        }
        let before = topRight(object)
        let after = topRight(expanded)
        let anchor = hypot(before.x - after.x, before.y - after.y) < 0.001
        let alreadyFits = TextRenderer.expandedFrame(for: expanded, from: 24) == nil
        object.text?.size = 18
        let reduction = TextRenderer.expandedFrame(for: object, from: 24) == nil
        return ProbeResult(name, anchor && alreadyFits && reduction,
                           "Right anchor: \(anchor). Full text fits after growth: \(alreadyFits). Decreasing size: \(reduction).")
    }

    static func fitTextFrame() -> ProbeResult {
        let name = "Fit text frame"
        var object = CanvasObject(kind: .text, x: 120, y: 180, width: 380, height: 240)
        object.rotation = 32
        object.flippedHorizontally = true
        for alignment in [TextParagraphAlignment.left, .center, .right] {
            object.text = TextSettings(content: "Curva\nТекст", size: 32, alignment: alignment)
            guard let fitted = TextRenderer.fittedFrame(for: object), fitted.width < object.width,
                  fitted.height < object.height, fitted.text == object.text else {
                return ProbeResult(name, false, "Could not shrink the \(alignment.rawValue) text frame.")
            }
            let anchor: (CanvasObject) -> CGPoint = { layer in
                let frame = layer.localFrame
                let x = alignment == .left ? frame.minX : (alignment == .right ? frame.maxX : frame.midX)
                return CGPoint(x: x, y: frame.minY).applying(layer.documentTransform)
            }
            let before = anchor(object)
            let after = anchor(fitted)
            guard hypot(after.x - before.x, after.y - before.y) < 0.001 else {
                return ProbeResult(name, false, "The text anchor moved when fitting \(alignment.rawValue) text.")
            }
        }
        return ProbeResult(name, true, "Left, center, and right alignment kept their anchors on a rotated and flipped layer.")
    }

    static func run() -> ProbeResult {
        let name = "Text on path"
        do {
            var start = PathNode(anchor: CGPoint(x: 70, y: 145))
            start.outgoing = PathPoint(CGPoint(x: 145, y: 55))
            var end = PathNode(anchor: CGPoint(x: 410, y: 145))
            end.incoming = PathPoint(CGPoint(x: 335, y: 70))
            guard let source = VectorPath.object(nodes: [start, end], closed: false),
                  var layer = TextPlacement.alongPath.makeLayer(from: source), let baseline = layer.text?.baseline else {
                return ProbeResult(name, false, "Could not create an editable text layer from an open curve.")
            }

            let path = baseline.path(in: layer.localFrame)
            let forward = TextCurve(path: path)
            let reversed = TextCurve(path: path, reversed: true)
            guard abs(forward.length - reversed.length) < 0.001,
                  let first = forward.position(at: 0), let last = reversed.position(at: reversed.length),
                  hypot(first.point.x - last.point.x, first.point.y - last.point.y) < 0.001 else {
                return ProbeResult(name, false, "Reversing the curve changed its length or endpoints.")
            }

            var document = try ProjectDocument(name: "Curve text", size: ProjectSize(width: 480, height: 300))
            layer.text?.content = "Curva"
            layer.text?.size = 32
            document.artboards[0].objects = [layer]
            let forwardInk = try inkWidth(in: document.artboards[0], columns: 0..<240)

            layer.text?.reversedBaseline = true
            document.artboards[0].objects = [layer]
            let data = try JSONEncoder().encode(document)
            let reopened = try ProjectDocument.decode(contents: data, version: ProjectDocument.currentSchema)
            try reopened.validate()
            let reverseInk = try inkWidth(in: reopened.artboards[0], columns: 240..<480)
            let passed = reopened == document && forwardInk > 35 && reverseInk > 35
            return ProbeResult(name, passed,
                               "Save and reopen: \(reopened == document). Forward ink columns: \(forwardInk). Reversed ink columns: \(reverseInk).")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    static func insideShape() -> ProbeResult {
        let name = "Text in shape"
        do {
            let outer = rectangleNodes(CGRect(x: 40, y: 30, width: 400, height: 240))
            let hole = rectangleNodes(CGRect(x: 170, y: 90, width: 140, height: 120))
            guard let geometry = VectorPath.fit(contours: [outer, hole], closed: true) else {
                return ProbeResult(name, false, "Could not create the compound shape.")
            }
            let frame = geometry.frame
            var source = CanvasObject(kind: .path, x: Double(frame.minX), y: Double(frame.minY),
                                      width: Double(frame.width), height: Double(frame.height))
            source.vectorPath = geometry.path
            guard var layer = TextPlacement.insideShape.makeLayer(from: source),
                  layer.text?.container?.contours.count == 2 else {
                return ProbeResult(name, false, "The text layer did not preserve the shape and its hole.")
            }

            var document = try ProjectDocument(name: "Area text", size: ProjectSize(width: 480, height: 300))
            layer.text?.content = String(repeating: "Curva text wraps inside the shape. ", count: 40)
            layer.text?.size = 18
            document.artboards[0].objects = [layer]
            let data = try JSONEncoder().encode(document)
            let restored = try ProjectDocument.decode(contents: data, version: ProjectDocument.currentSchema)
            try restored.validate()

            let passed = try withRenderedPixels(in: restored.artboards[0]) { pixel in
                let rows = 100..<200
                let leftInk = rows.contains { y in (50..<160).contains { pixel($0, y) > 127 } }
                let rightInk = rows.contains { y in (320..<425).contains { pixel($0, y) > 127 } }
                let holeIsClear = rows.allSatisfy { y in
                    (180..<300).allSatisfy { pixel($0, y) == 0 }
                }
                return restored == document && leftInk && rightInk && holeIsClear
            }
            return ProbeResult(name, passed == true, "Save and reopen, multiline flow on both sides, and a clear hole.")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    static func strokePlacement() -> ProbeResult {
        let name = "Stroke placement on letter outlines"
        do {
            var text = CanvasObject(kind: .text, x: 30, y: 30, width: 280, height: 190)
            text.text = TextSettings(content: "O", size: 110)
            var layer = try text.outlinedText()
            let path = layer.documentPath
            let outer = path.boundingBoxOfPath
            guard let contours = VectorPath.readContours(path), contours.count == 2 else {
                return ProbeResult(name, false, "The O did not produce two closed contours.")
            }
            let hole = contours.map { VectorPath.makePath($0.nodes, closed: true).boundingBoxOfPath }
                .min { $0.width < $1.width } ?? .null
            let y = outer.midY
            let fillSide = [CGPoint(x: outer.minX + 3, y: y), CGPoint(x: hole.minX - 3, y: y)]
            let emptySide = [CGPoint(x: outer.minX - 3, y: y), CGPoint(x: hole.minX + 3, y: y)]
            guard fillSide.allSatisfy({ path.contains($0) }), emptySide.allSatisfy({ !path.contains($0) }) else {
                return ProbeResult(name, false, "Stroke samples do not straddle the letter and hole edges.")
            }

            var board = Artboard(id: UUID(), width: 320, height: 240)
            for placement in [StrokePlacement.inside, .outside] {
                layer.style = LayerStyle(fill: .none, stroke: ShapeStroke(width: 8, placement: placement))
                board.objects = [layer]
                let expectedInk = placement == .inside ? fillSide : emptySide
                let expectedClear = placement == .inside ? emptySide : fillSide
                guard expectedInk.allSatisfy({ (SceneRenderer.sample(board, at: $0, images: [:])?.alpha ?? 0) > 0.9 }),
                      expectedClear.allSatisfy({ SceneRenderer.sample(board, at: $0, images: [:])?.alpha == 0 }) else {
                    return ProbeResult(name, false, "The \(placement.rawValue) stroke crossed an edge of the O.")
                }
            }
            let thinBand = insideStrokeOnThinBand()
            return ProbeResult(name, thinBand, "Both placements stayed on their assigned side. Thin filled band: \(thinBand).")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    private static func insideStrokeOnThinBand() -> Bool {
        let frame = CGRect(x: 30, y: 30, width: 90, height: 90)
        let outer = rectangleNodes(frame)
        let inner = Array(rectangleNodes(frame.insetBy(dx: 4, dy: 4)).reversed())
        let path = VectorPath.normalized([outer, inner], closed: true, in: frame)
        var layer = CanvasObject(kind: .path, x: 30, y: 30, width: 90, height: 90)
        layer.vectorPath = path
        let fill = RGBA(red: 1, green: 0, blue: 0, alpha: 1)
        let blue = RGBA(red: 0, green: 0, blue: 1, alpha: 1)
        let point = CGPoint(x: 32, y: 75)
        let hole = CGPoint(x: 36, y: 75)
        var board = Artboard(id: UUID(), width: 160, height: 160)

        layer.style = LayerStyle(stroke: ShapeStroke(width: 4, placement: .inside, customColor: blue), customFill: fill)
        board.objects = [layer]
        let thick = SceneRenderer.sample(board, at: point, images: [:])
        let clear = SceneRenderer.sample(board, at: hole, images: [:])?.alpha == 0
        layer.style?.stroke.width = 1
        board.objects = [layer]
        let thin = SceneRenderer.sample(board, at: point, images: [:])
        return (thick?.blue ?? 0) > 0.9 && clear && (thin?.red ?? 0) > 0.9
    }

    static func conversion() -> ProbeResult {
        let name = "Convert text to path"
        do {
            var text = CanvasObject(kind: .text, x: 30, y: 30, width: 320, height: 190)
            text.text = TextSettings(content: " O ", size: 90)
            text.style = LayerStyle(opacity: 0.6)
            let outline = try text.outlinedText()
            let path = outline.documentPath
            let bounds = path.boundingBoxOfPath
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let side = CGPoint(x: bounds.minX + bounds.width * 0.07, y: bounds.midY)
            guard outline.id == text.id, outline.kind == .path, outline.text == nil, outline.isValid,
                  outline.style?.opacity == 0.6, !path.contains(center), path.contains(side) else {
                return ProbeResult(name, false, "The converted O lost its hole, ink, identity, or opacity.")
            }

            let source = CanvasObject(kind: .line, x: 55, y: 120, width: 280, height: 40)
            guard var curved = TextPlacement.alongPath.makeLayer(from: source) else {
                return ProbeResult(name, false, "Could not create a text baseline.")
            }
            curved.text?.content = "Curva"
            curved.text?.size = 32
            let curvedOutline = try curved.outlinedText()
            guard curvedOutline.documentPath.boundingBoxOfPath.width > 35 else {
                return ProbeResult(name, false, "Glyphs did not retain their placement along the baseline.")
            }

            text.text?.content = "A🙂"
            do {
                _ = try text.outlinedText()
                return ProbeResult(name, false, "A color glyph was lost during conversion.")
            } catch TextOutlineError.unavailableGlyph {
                return ProbeResult(name, true, "The O retained its hole. Curved glyphs retained their positions. Color emoji left the text editable.")
            }
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    private static func rectangleNodes(_ frame: CGRect) -> [PathNode] {
        [
            CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
            CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)
        ].map { PathNode(anchor: $0) }
    }

    private static func inkWidth(in artboard: Artboard, columns: Range<Int>) throws -> Int {
        try withRenderedPixels(in: artboard) { pixel in
            columns.filter { x in
                (0..<artboard.height).contains { pixel(x, $0) > 127 }
            }.count
        } ?? 0
    }

    private static func withRenderedPixels<Result>(
        in artboard: Artboard, read: ((Int, Int) -> UInt8) -> Result
    ) throws -> Result? {
        let stride = artboard.width * 4
        guard let context = CGContext(
            data: nil, width: artboard.width, height: artboard.height, bitsPerComponent: 8,
            bytesPerRow: stride, space: SceneRenderer.colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ), let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        let height = CGFloat(artboard.height)
        context.clear(CGRect(x: 0, y: 0, width: CGFloat(artboard.width), height: height))
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        try SceneRenderer.draw(artboard, in: context, background: nil) { _ in nil }
        return withExtendedLifetime(context) {
            read { x, y in bytes[y * stride + x * 4 + 3] }
        }
    }
}
