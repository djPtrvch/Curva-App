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
            let handles = moved.centerX == 0.75 && moved.centerY == 0.25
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
            return ProbeResult(
                "Angular, stroke and effects", strokes && angular && effects && hex && reopened && handles && picker && fileMatches,
                "Stroke: \(strokes). Angular and handles: \(angular && handles). Mask, shadow and blur: \(effects). HEX and sampler: \(hex && picker). Reload and export: \(reopened && fileMatches)."
            )
        } catch {
            return ProbeResult("Angular, stroke and effects", false, error.localizedDescription)
        }
    }

    static func gradientStops() -> ProbeResult {
        let name = "Gradient color stops and alpha"
        do {
            var gradient = ShapeGradient()
            let defaultStops = gradient.resolvedStops
            guard defaultStops.count == 2, let clearStop = gradient.addStop(),
                  let extraStop = gradient.addStop() else {
                return ProbeResult(name, false, "Could not grow the two default stops to four.")
            }
            gradient.setColor(RGBA(red: 0, green: 1, blue: 0, alpha: 0), for: clearStop)
            let geometry = GradientGeometry(frame: CGRect(x: -50, y: -50, width: 100, height: 100),
                                            value: gradient)
            gradient = geometry.editing(.stop(clearStop), to: CGPoint(x: 10, y: 0),
                                        mode: .linear, original: gradient)
            let moved = gradient.resolvedStops.first { $0.id == clearStop }?.position == 0.6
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
            gradient.removeStop(defaultStops[0].id)
            gradient.removeStop(extraStop)
            let removal = gradient.resolvedStops.count == 3 && gradient.resolvedStops[0] == defaultStops[0]
            let migrated = try checksLegacyGradient()
            return ProbeResult(name, alpha && moved && reopened && removal && migrated,
                               "Independent alpha: \(alpha). Move stop: \(moved). Reload: \(reopened). Remove stop: \(removal). v10: \(migrated).")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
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
