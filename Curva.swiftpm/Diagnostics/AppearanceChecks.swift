import CoreGraphics
import Foundation
import ImageIO

enum AppearanceChecks {
    private static let modes: [(LayerBlend, CGBlendMode)] = [
        (.normal, .normal), (.multiply, .multiply), (.screen, .screen), (.overlay, .overlay),
        (.darken, .darken), (.lighten, .lighten), (.colorDodge, .colorDodge), (.colorBurn, .colorBurn),
        (.softLight, .softLight), (.hardLight, .hardLight), (.difference, .difference), (.exclusion, .exclusion),
        (.hue, .hue), (.saturation, .saturation), (.color, .color), (.luminosity, .luminosity)
    ]

    private static let backdrop = RGBA(red: 0.64, green: 0.28, blue: 0.76, alpha: 0.60)
    private static let foreground = RGBA(red: 0.21, green: 0.83, blue: 0.35, alpha: 0.80)

    static func textAppearance() -> ProbeResult {
        let name = "Text gradient, stroke and emoji"
        do {
            let red = RGBA(red: 1, green: 0, blue: 0, alpha: 1)
            let blue = RGBA(red: 0, green: 0, blue: 1, alpha: 1)
            let green = RGBA(red: 0, green: 1, blue: 0, alpha: 1)
            let gradient = ShapeGradient(customFirst: red, customLast: blue)
            var text = CanvasObject(kind: .text, x: 20, y: 16, width: 200, height: 85)
            text.text = TextSettings(content: "MMMM", size: 48)
            text.style = LayerStyle(fill: .linear, gradient: gradient,
                                    stroke: ShapeStroke(width: 4, placement: .outside, customColor: green))
            var emoji = CanvasObject(kind: .text, x: 20, y: 104, width: 100, height: 80)
            emoji.text = TextSettings(content: "🙂", size: 48)
            var board = Artboard(id: UUID(), width: 240, height: 192)
            board.objects = [text, emoji]
            let plainEmoji = try render(board)
            emoji.style = LayerStyle(fill: .radial, gradient: gradient)
            board.objects = [text, emoji]
            let styled = try render(board)

            var redInk = false
            var blueInk = false
            var strokeInk = false
            for y in stride(from: 22, to: 73, by: 4) {
                for x in stride(from: 20, to: 205, by: 4) {
                    let pixel = try RasterChecks.pixel(in: styled, x: x, y: y)
                    guard pixel[3] > 230 else { continue }
                    redInk = redInk || Int(pixel[0]) > Int(pixel[2]) + 25
                    blueInk = blueInk || Int(pixel[2]) > Int(pixel[0]) + 25
                    strokeInk = strokeInk || pixel[1] > 230
                }
            }

            var nativeInk = false
            var emojiMatches = true
            for y in stride(from: 112, to: 165, by: 5) {
                for x in stride(from: 24, to: 76, by: 5) {
                    let original = try RasterChecks.pixel(in: plainEmoji, x: x, y: y)
                    let actual = try RasterChecks.pixel(in: styled, x: x, y: y)
                    nativeInk = nativeInk || (original[3] > 230 && original[0] > original[2])
                    emojiMatches = emojiMatches && zip(original, actual).allSatisfy {
                        abs(Int($0.0) - Int($0.1)) <= 2
                    }
                }
            }
            let packed = try JSONEncoder().encode(board)
            let restored = try JSONDecoder().decode(Artboard.self, from: packed)
            let converted = try text.outlinedText()
            let retainedStyle = restored == board && converted.style == text.style
            return ProbeResult(name, redInk && blueInk && strokeInk && nativeInk && emojiMatches && retainedStyle,
                               "Gradient ends: \(redInk && blueInk). Stroke: \(strokeInk). Native emoji: \(nativeInk && emojiMatches). Saved and converted appearance: \(retainedStyle).")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    static func blends() -> ProbeResult {
        do {
            var board = Artboard(id: UUID(), width: modes.count * 16, height: 12)
            for (index, (mode, _)) in modes.enumerated() {
                let x = Double(index * 16)
                var below = CanvasObject(kind: .rectangle, x: x, y: 0, width: 12, height: 12)
                below.style = LayerStyle(customFill: backdrop)
                var above = CanvasObject(kind: .rectangle, x: x + 4, y: 0, width: 12, height: 12)
                above.style = LayerStyle(opacity: 0.65, blend: mode, customFill: foreground)
                board.objects += [below, above]
            }
            let actual = try render(board)
            var failures: [String] = []
            for (index, (mode, referenceMode)) in modes.enumerated() {
                let expectedContext = try bitmap(width: 4, height: 4)
                expectedContext.setFillColor(backdrop.cgColor)
                expectedContext.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
                expectedContext.setBlendMode(referenceMode)
                expectedContext.setAlpha(0.65)
                expectedContext.setFillColor(foreground.cgColor)
                expectedContext.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
                guard let expected = expectedContext.makeImage() else { throw RasterError.encodingFailed }
                let sample = try RasterChecks.pixel(in: actual, x: index * 16 + 7, y: 5)
                let target = try RasterChecks.pixel(in: expected, x: 2, y: 2)
                if zip(sample, target).contains(where: { abs(Int($0.0) - Int($0.1)) > 3 }) {
                    failures.append(mode.rawValue)
                }
            }
            return ProbeResult("16 blend modes", failures.isEmpty,
                               failures.isEmpty ? "All sampled pixels matched Core Graphics with partially transparent layers."
                                                : "Mismatch: \(failures.joined(separator: ", ")).")
        } catch {
            return ProbeResult("16 blend modes", false, error.localizedDescription)
        }
    }

    static func effectsAndStroke() -> ProbeResult {
        do {
            let board = try effectFixture()
            let image = try render(board)
            let inward = try RasterChecks.pixel(in: image, x: 7, y: 17)
            let empty = try RasterChecks.pixel(in: image, x: 3, y: 17)
            let outward = try RasterChecks.pixel(in: image, x: 40, y: 17)
            let strokes = inward[3] > 230 && empty[3] == 0 && outward[3] > 230
            let strokeSelection = board.objects[1].contains(CGPoint(x: 39.5, y: 17.5), lineTolerance: 0)
                && !board.objects[0].contains(CGPoint(x: 3.5, y: 17.5), lineTolerance: 0)
            let belowSeam = try RasterChecks.pixel(in: image, x: 104, y: 24)
            let aboveSeam = try RasterChecks.pixel(in: image, x: 104, y: 20)
            let angular = belowSeam[0] > 170 && belowSeam[2] < 90 && aboveSeam[2] > 170 && aboveSeam[0] < 90
            let clipped = try RasterChecks.pixel(in: image, x: 14, y: 58)
            let center = try RasterChecks.pixel(in: image, x: 24, y: 68)
            let shadow = try RasterChecks.pixel(in: image, x: 54, y: 74)
            let blur = try RasterChecks.pixel(in: image, x: 100, y: 81)
            let effects = clipped[3] < 35 && center[2] > 160 && (140...225).contains(Int(center[3]))
                && Int(shadow[0]) > Int(shadow[1]) + 50 && (60...180).contains(Int(shadow[3])) && blur[3] > 0
            let hex = RGBA(hex: "#FF804080")?.hex == "#FF804080"
            let sample = SceneRenderer.sample(board, at: CGPoint(x: 24.5, y: 68.5), images: [:])
            let picker = (sample?.blue ?? 0) > 0.80 && (0.60...0.85).contains(sample?.alpha ?? 0)
            let geometry = GradientGeometry(frame: CGRect(x: -30, y: -20, width: 60, height: 40),
                                            value: ShapeGradient())
            let moved = geometry.editing(.center, to: CGPoint(x: 15, y: -10), mode: .angular, original: ShapeGradient())
            let handles = moved.centerX == 0.75 && moved.centerY == 0.25 && checksVectorGrips()
            let export = try RasterIO.export(board, from: FileManager.default.temporaryDirectory,
                                             options: RasterExportOptions(), name: "Effects")
            defer { try? FileManager.default.removeItem(at: export.deletingLastPathComponent()) }
            let fileMatches: Bool
            if let source = CGImageSourceCreateWithURL(export as CFURL, nil),
               let exported = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                let output = try RasterChecks.pixel(in: exported, x: 54, y: 74)
                fileMatches = zip(output, shadow).allSatisfy { abs(Int($0.0) - Int($0.1)) <= 3 }
            } else {
                fileMatches = false
            }
            let packed = try JSONEncoder().encode(board)
            let reopened = try JSONDecoder().decode(Artboard.self, from: packed) == board
            let migrated = try checksAppearanceMigration(board)
            let strokeChecks = strokes && strokeSelection
            let persistence = reopened && fileMatches && migrated
            return ProbeResult(
                "Angular, stroke and effects", strokeChecks && angular && effects && hex && handles && picker && persistence,
                "Stroke and selection: \(strokeChecks). Angular and handles: \(angular && handles). Mask, shadow and blur: \(effects). HEX and sampler: \(hex && picker). Reload and export: \(reopened && fileMatches). v18: \(migrated)."
            )
        } catch {
            return ProbeResult("Angular, stroke and effects", false, error.localizedDescription)
        }
    }

    private static func checksVectorGrips() -> Bool {
        let center = CGPoint(x: 84, y: 233)
        let end = CGPoint(x: 377, y: 233)
        let grips = GradientVectorGrips(start: center, center: center, end: end, avoiding: [end])
        let movedEnd = CGPoint(x: end.x + 10, y: end.y)
        let moved = GradientVectorGrips(start: center, center: center, end: movedEnd, avoiding: [end],
                                       dragging: (.direction, grips.endOffset))
        return grips.start == center && grips.center == center && grips.end.y == end.y
            && abs(grips.end.x - end.x) >= 26 && moved.end.x - grips.end.x == 10 && moved.end.y == end.y
    }

    static func gradientStops() -> ProbeResult {
        let name = "Gradient color stop editing"
        do {
            var gradient = ShapeGradient()
            let defaultStops = gradient.resolvedStops
            guard defaultStops.count == 2, let clearStop = gradient.addStop(at: 0.45),
                  let extraStop = gradient.addStop(at: 0.25) else {
                return ProbeResult(name, false, "Could not grow the two default stops to four.")
            }
            gradient.setColor(RGBA(red: 0, green: 1, blue: 0, alpha: 0), for: clearStop)
            gradient.setPosition(0.1, for: defaultStops[0].id)
            gradient.setPosition(0.9, for: defaultStops[1].id)
            gradient.setPosition(0.6, for: clearStop)
            let moved = gradient.resolvedStops.map(\.position) == [0.1, 0.25, 0.6, 0.9]
            var object = CanvasObject(kind: .rectangle, x: 0, y: 0, width: 100, height: 100)
            object.style = LayerStyle(fill: .linear, gradient: gradient)
            let board = Artboard(id: UUID(), width: 100, height: 100, objects: [object])
            let image = try render(board)
            let left = try RasterChecks.pixel(in: image, x: 0, y: 50)
            let middle = try RasterChecks.pixel(in: image, x: 60, y: 50)
            let right = try RasterChecks.pixel(in: image, x: 99, y: 50)
            let alpha = left[3] > 230 && middle[3] < 15 && right[3] > 230
            let packed = try JSONEncoder().encode(board)
            let reopened = try JSONDecoder().decode(Artboard.self, from: packed) == board
            gradient.removeStop(clearStop)
            gradient.removeStop(extraStop)
            gradient.removeStop(defaultStops[0].id)
            let minimum = gradient.resolvedStops.map(\.id) == defaultStops.map(\.id)
            let migrated = try checksLegacyGradient()
            return ProbeResult(name, alpha && moved && reopened && minimum && migrated,
                               "Preserved alpha: \(alpha). Move stops: \(moved). Reload: \(reopened). Minimum two: \(minimum). v10: \(migrated).")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    private static func checksAppearanceMigration(_ board: Artboard) throws -> Bool {
        var document = try ProjectDocument(name: "Appearance v18")
        document.artboards = [board]
        let encoded = try JSONEncoder().encode(document)
        guard var legacy = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return false }
        legacy["schemaVersion"] = 18
        let payload = try JSONSerialization.data(withJSONObject: legacy)
        let restored = try ProjectDocument.decode(contents: payload, version: 18)
        try restored.validate()
        return restored.schemaVersion == ProjectDocument.currentSchema && restored.artboards == [board]
    }

    private static func checksLegacyGradient() throws -> Bool {
        var document = try ProjectDocument(name: "Gradient v10")
        let middleColor = RGBA(red: 1, green: 0, blue: 1, alpha: 0.4)
        let gradient = ShapeGradient(midpoint: 0.3, customMiddle: middleColor)
        var object = CanvasObject(kind: .rectangle, x: 0, y: 0, width: 50, height: 50)
        object.style = LayerStyle(fill: .radial, gradient: gradient)
        document.artboards[0].objects = [object]
        let encoded = try JSONEncoder().encode(document)
        guard var legacy = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return false }
        legacy["schemaVersion"] = 10
        let payload = try JSONSerialization.data(withJSONObject: legacy)
        let restored = try ProjectDocument.decode(contents: payload, version: 10)
        try restored.validate()
        let stops = restored.artboards[0].objects[0].style?.gradient.resolvedStops ?? []
        return stops.count == 3 && stops[1].position == 0.3 && stops[1].color == middleColor
    }

    private static func effectFixture() throws -> Artboard {
        var board = Artboard(id: UUID(), width: 120, height: 100)
        var inside = CanvasObject(kind: .rectangle, x: 6, y: 7, width: 26, height: 23)
        inside.style = LayerStyle(fill: .none, stroke: ShapeStroke(color: .orange, width: 5, placement: .inside))
        var outside = CanvasObject(kind: .rectangle, x: 43, y: 7, width: 26, height: 23)
        outside.style = LayerStyle(fill: .none, stroke: ShapeStroke(color: .orange, width: 5, placement: .outside))
        var angular = CanvasObject(kind: .rectangle, x: 75, y: 8, width: 35, height: 28)
        var gradient = ShapeGradient(
            customFirst: RGBA(hex: "FF0000"), customMiddle: RGBA(hex: "00FF00"), customLast: RGBA(hex: "0000FF")
        )
        gradient.preserveLegacyStops()
        angular.style = LayerStyle(fill: .angular, gradient: gradient)
        var group = CanvasObject(kind: .group, x: 0, y: 0, width: 1, height: 1)
        guard let red = RGBA(hex: "FF0000") else { throw RasterError.invalidImage }
        group.style = LayerStyle(opacity: 0.8, effects: LayerEffects(
            shadow: ShadowStyle(color: red, opacity: 0.6, x: 30, y: 6, blur: 0)
        ), mask: .ellipse)
        var child = CanvasObject(kind: .rectangle, x: 14, y: 58, width: 20, height: 20)
        child.parentID = group.id
        var edge = CanvasObject(kind: .rectangle, x: 103, y: 70, width: 18, height: 40)
        edge.style = LayerStyle(effects: LayerEffects(blur: 3))
        board.objects = [inside, outside, angular, group, child, edge]
        return board
    }

    private static func render(_ board: Artboard) throws -> CGImage {
        let context = try bitmap(width: board.width, height: board.height)
        context.translateBy(x: 0, y: CGFloat(board.height))
        context.scaleBy(x: 1, y: -1)
        try SceneRenderer.draw(board, in: context, background: nil) { _ in nil }
        guard let image = context.makeImage() else { throw RasterError.encodingFailed }
        return image
    }

    private static func bitmap(width: Int, height: Int) throws -> CGContext {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: SceneRenderer.colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw RasterError.encodingFailed }
        context.clear(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        return context
    }
}
