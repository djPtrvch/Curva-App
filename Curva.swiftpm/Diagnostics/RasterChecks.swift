import CoreGraphics
import Foundation
import ImageIO

enum RasterChecks {
    static func run() async -> [ProbeResult] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CurvaRasterCheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let orientation = await Task.detached { checkOrientation(in: root) }.value
        let roundTrip = await checkRoundTrip(in: root)
        let adjustments = await checkAdjustments(in: root)
        let crop = await checkCropEdges()
        let advanced = await checkAdvancedAdjustments(in: root)
        let mask = await checkRasterMask(in: root)
        let maskHandles = checkRasterMaskHandles()
        let lasso = await checkRasterLasso(in: root)
        let wand = await checkRasterWand(in: root)
        let clipboard = await checkRasterSelectionClipboard(in: root)
        return [orientation, roundTrip, adjustments, crop, advanced, mask, maskHandles, lasso, wand, clipboard, checkSelectionAlpha(), checkLocalCorrection(), checkMaskBrush(), checkEdgeNoise(), checkImageTrace(), checkColorTrace()]
    }

    private static func checkImageTrace() -> ProbeResult {
        let size = 14
        var rgba = [UInt8](repeating: 255, count: size * size * 4)
        for y in 1..<9 {
            for x in 2..<12 where !(4..<8).contains(x) || !(3..<6).contains(y) {
                for channel in 0..<3 { rgba[(y * size + x) * 4 + channel] = 0 }
            }
        }
        do {
            guard let path = try TracePalette.fills(rgba, width: size, height: size).first?.path else { throw ImageTrace.Failure.empty }
            let saved = try JSONEncoder().encode(path)
            let reopened = try JSONDecoder().decode(VectorPath.self, from: saved)
            let geometry = reopened.path(in: CGRect(x: 0, y: 0, width: size, height: size))
            let ok = reopened == path && path.contours.count == 2 && path.nodeCount == 8
                && geometry.contains(CGPoint(x: 3, y: 2)) && !geometry.contains(CGPoint(x: 5, y: 4))
                && !geometry.contains(CGPoint(x: 3, y: 11))
            return ProbeResult("Image Trace", ok, "Editable ring and hole survive a document path round-trip.")
        } catch { return ProbeResult("Image Trace", false, error.localizedDescription) }
    }

    static func checkColorTrace() -> ProbeResult {
        let w = 190, h = 160
        let corners = [CGPoint(x: 12, y: 145), CGPoint(x: 123, y: 9), CGPoint(x: 171, y: 127)]
        var pixels = [UInt8](repeating: 255, count: w*h*4)
        for y in 0..<h {
            for x in 0..<w {
                let inside = corners.indices.allSatisfy { i in
                    let a = corners[i], b = corners[(i+1)%3]
                    return (b.x-a.x)*(CGFloat(y)+0.5-a.y) >= (b.y-a.y)*(CGFloat(x)+0.5-a.x)
                }
                let index = (y*w+x)*4
                if inside {
                    pixels[index+1] = 0
                    pixels[index+2] = 0
                } else if (2..<16).contains(x) && (2..<16).contains(y) {
                    for channel in 0..<3 { pixels[index+channel] = 77 }
                }
            }
        }
        do {
            let fills = try TracePalette.fills(pixels, width: w, height: h)
            let triangle = fills.first { $0.color.red == 1 && $0.color.green == 0 }
            let gray = fills.first { $0.color.red == 77.0/255 && $0.color.blue == 77.0/255 }
            let ok = fills.count == 2 && gray?.path.nodeCount == 4 && triangle?.path.nodeCount == 3
            return ProbeResult("Color Image Trace", ok, "Red triangle with three straight sides and a separate gray square.")
        } catch { return ProbeResult("Color Image Trace", false, error.localizedDescription) }
    }

    private static func checkEdgeNoise() -> ProbeResult {
        let w = 33, h = 25
        let rgba = [UInt8](repeating: 120, count: w*h*4)
        var mask = Data(count: w*h)
        for y in 0..<h {
            for x in 16..<w { mask[y*w+x] = 255 }
        }
        let tooth = 12*w+15
        mask[tooth] = 255
        let result = rgba.withUnsafeBufferPointer { EdgeMatting.refine(mask, rgba: $0, width: w, height: h) }
        let ok = result[tooth] < mask[tooth] && result[12*w+20] == 255 && result[12*w+10] == 0
        return ProbeResult("Silhouette edge noise", ok, "An isolated protrusion is attenuated; distant coverage is preserved.")
    }

    private static func checkSelectionAlpha() -> ProbeResult {
        let w = 1536
        let ramp = Data((0..<w).map { UInt8($0 % 256) })
        let region = RasterWandRegion(width: w, height: 1, bits: Data(), alpha: ramp)
        let binary = RasterWandRegion(width: 2, height: 1, bits: Data([1]))
        let added = region.combining(binary, mode: .add)
        let removed = region.combining(binary, mode: .subtract)
        let inverse = region.inverted(inside: RasterCrop())
        let mask = RasterSelectionRegion.wand(region).mask(inverted: false)
        let stored = try? JSONEncoder().encode(mask)
        let reopened = stored.flatMap { try? JSONDecoder().decode(RasterLayerMask.self, from: $0) }
        let passed = mask.isValid && reopened == mask && added?.coverage(50) == 255
            && removed?.coverage(50) == 0 && removed?.coverage(801) == ramp[801]
            && inverse?.coverage(50) == 205
        return ProbeResult("Selection alpha", passed, "1536 px, 256 alpha levels, mixed selections and persistence.")
    }

    static func checkLocalCorrection() -> ProbeResult {
        let w = 80, h = 60
        var rgba = [UInt8](repeating: 255, count: w*h*4)
        for y in 0..<h {
            for x in 0..<w {
                let value: UInt8 = (38...42).contains(x) && (15...45).contains(y) ? 80 : 200
                for c in 0..<3 { rgba[4*(y*w+x)+c] = value }
            }
        }
        let point = PathPoint(CGPoint(x: 0.5,y: 0.5))
        let restore = MaskBrushStroke(mode: .restore, size: 20, points: [point])
        let erase = MaskBrushStroke(mode: .erase, size: 20, points: [point])
        do {
            let empty = Data(count: w*h)
            let restored = try LocalMaskCorrection.apply(mask: empty, rgba: rgba, width: w, height: h, stroke: restore)
            guard let restored else { return ProbeResult("Local mask correction", false, "Restore missed the strip.") }
            let erased = try LocalMaskCorrection.apply(mask: restored, rgba: rgba, width: w, height: h, stroke: erase)
            let passed = restored[40*w+40] == 255 && restored[30*w+45] == 0 && erased == empty
            return ProbeResult("Local mask correction", passed, "A point selects a narrow strip and preserves its adjacent background.")
        } catch { return ProbeResult("Local mask correction", false, error.localizedDescription) }
    }

    private static func checkMaskBrush() -> ProbeResult {
        do {
            let ref = try RasterIO.prepare(fixture(format: .png)).reference
            let region = RasterWandRegion(width: 32, height: 16, bits: Data(), alpha: Data(repeating: 255, count: 512))
            let base = try RasterWandRenderer.image(for: region, inverted: false)
            let point = PathPoint(CGPoint(x: 0.5, y: 0.5))
            let erase = MaskBrushStroke(mode: .erase, size: 8, points: [point])
            let restore = MaskBrushStroke(mode: .restore, size: 8, points: [point])
            func center(_ strokes: [MaskBrushStroke]) throws -> UInt8? {
                let image = try RasterMaskBrush.render(base: base, strokes: strokes, reference: ref, width: 32, height: 16)
                guard let data = image.dataProvider?.data else { return nil }
                return CFDataGetBytePtr(data)[8 * image.bytesPerRow + 16]
            }
            let hidden = try center([erase])
            let visible = try center([erase, restore])
            return ProbeResult("Erase and restore mask", hidden == 0 && visible == 255, "Two strokes change only mask coverage.")
        } catch { return ProbeResult("Erase and restore mask", false, error.localizedDescription) }
    }

    private static func checkOrientation(in root: URL) -> ProbeResult {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let data = try fixture(format: .jpeg, orientation: 6)
            let imported = try RasterIO.prepare(data)
            let url = root.appendingPathComponent("orientation.jpg")
            try data.write(to: url)
            let oriented = try RasterIO.image(at: url, reference: imported.reference, preview: false)
            let correct = imported.reference.width == 16 && imported.reference.height == 32
                && oriented.width == 16 && oriented.height == 32
            return ProbeResult("JPEG EXIF orientation", correct, "Stored 32 × 16; decoded \(oriented.width) × \(oriented.height).")
        } catch {
            return ProbeResult("JPEG EXIF orientation", false, error.localizedDescription)
        }
    }

    private static func checkRoundTrip(in root: URL) async -> ProbeResult {
        let store = ProjectStore(root: root.appendingPathComponent("Projects"))
        do {
            let original = try await store.create(name: "Raster Test")
            let prepared = try await Task.detached { try RasterIO.prepare(fixture(format: .png)) }.value
            var resized = original.document
            resized.artboards[0].width = 80
            resized.artboards[0].height = 60
            let document = try await store.save(resized, over: original)
            let imported = try await store.importRaster(prepared, into: document)
            guard let object = imported.document.artboards[0].objects.last,
                  let cropped = object.cropped(to: RasterCrop(left: 0.25)),
                  cropped.width == 24, cropped.x == object.x + 8 else {
                return ProbeResult("Raster round-trip", false, "Crop geometry did not match.")
            }

            var edited = imported.document
            edited.artboards[0].objects[0] = cropped
            let saved = try await store.save(edited, over: imported)
            let reopened = try await store.open(saved.id)
            guard reopened.document.artboards[0].objects == [cropped] else {
                return ProbeResult("Raster round-trip", false, "The cropped image layer did not reopen.")
            }
            let assets = await store.assetFolder(for: saved.id)
            let board = reopened.document.artboards[0]
            let reference = prepared.reference
            let result = try await Task.detached {
                try checkExports(board, assets: assets, reference: reference)
            }.value
            return result
        } catch {
            return ProbeResult("Raster round-trip", false, error.localizedDescription)
        }
    }

    private static func checkExports(_ artboard: Artboard, assets: URL, reference: RasterReference) throws -> ProbeResult {
        let png = try RasterIO.export(artboard, from: assets, options: RasterExportOptions(scale: 2), name: "PNG")
        defer { try? FileManager.default.removeItem(at: png.deletingLastPathComponent()) }
        let jpeg = try RasterIO.export(
            artboard, from: assets, options: RasterExportOptions(format: .jpeg, background: .green), name: "JPEG"
        )
        defer { try? FileManager.default.removeItem(at: jpeg.deletingLastPathComponent()) }

        let pngImage = try decode(png)
        let jpegImage = try decode(jpeg)
        let original = try Data(contentsOf: assets.appendingPathComponent(reference.filename))
        let pngCorner = try pixel(in: pngImage, x: 0, y: 0)
        let jpegCorner = try pixel(in: jpegImage, x: 0, y: 0)
        let absent = try pixel(in: pngImage, x: 50, y: 60)
        let painted = try pixel(in: pngImage, x: 72, y: 60)
        let transparent = pngCorner[3] == 0 && absent[3] == 0
            && painted[3] == 255 && painted[0] > 200
        let background = jpegCorner[1] > 140 && jpegCorner[0] < 100 && jpegCorner[2] < 140
        let size = pngImage.width == 160 && pngImage.height == 120
            && jpegImage.width == 80 && jpegImage.height == 60
        let unchanged = RasterIO.checksum(original) == reference.sha256
        return ProbeResult(
            "Raster round-trip", transparent && background && size && unchanged,
            "PNG crop and alpha: \(transparent). JPEG background: \(background). Sizes: \(size). Original hash: \(unchanged)."
        )
    }

    private static func checkAdjustments(in root: URL) async -> ProbeResult {
        let title = "Image adjustments round-trip"
        let store = ProjectStore(root: root.appendingPathComponent("Adjustments"))
        do {
            let original = try await store.create(name: "Adjustment Test", size: ProjectSize(width: 48, height: 32))
            let prepared = try await Task.detached { try RasterIO.prepare(fixture(format: .png)) }.value
            let imported = try await store.importRaster(prepared, into: original)
            let baseline = imported.document.artboards[0]

            var settings = ImageAdjustments()
            settings[.saturation] = -100
            var adjusted = imported.document
            adjusted.artboards[0].objects[0].raster?.adjustments = settings
            let saved = try await store.save(adjusted, over: imported)
            let reopened = try await store.open(saved.id)
            let active = reopened.document.artboards[0]
            guard active.objects.first?.raster?.adjustments == settings else {
                return ProbeResult(title, false, "Saved saturation did not reopen.")
            }

            settings.bypassed = true
            var bypassed = reopened.document
            bypassed.artboards[0].objects[0].raster?.adjustments = settings
            let bypassSave = try await store.save(bypassed, over: reopened)
            let bypassReopened = try await store.open(bypassSave.id)
            let bypass = bypassReopened.document.artboards[0]
            guard bypass.objects.first?.raster?.adjustments == settings else {
                return ProbeResult(title, false, "Saved bypass or saturation did not reopen.")
            }

            let assets = await store.assetFolder(for: reopened.id)
            return try await Task.detached {
                let reference = try adjustmentSamples(baseline, assets: assets, name: "Original")
                let adjusted = try adjustmentSamples(active, assets: assets, name: "Adjusted")
                let disabled = try adjustmentSamples(bypass, assets: assets, name: "Bypass")
                let original = reference.color
                let color = adjusted.color
                let redDominates = Int(original[0]) > Int(original[1]) + 25
                    && Int(original[0]) > Int(original[2]) + 25 && original[3] == 255
                let gray = abs(Int(color[0]) - Int(color[1])) <= 3
                    && abs(Int(color[1]) - Int(color[2])) <= 3 && color[3] == original[3]
                let matchesOriginal = disabled.color == original && disabled.alpha == reference.alpha
                let unchanged = try Data(contentsOf: assets.appendingPathComponent(prepared.reference.filename)) == prepared.original
                let pass = redDominates && gray && matchesOriginal && adjusted.alpha == 0 && unchanged
                let detail = "Original: \(original). Adjusted: \(color). Bypassed: \(disabled.color). "
                    + "Matches original: \(matchesOriginal). Alpha: \(adjusted.alpha). Original bytes unchanged: \(unchanged)."
                return ProbeResult(title, pass, detail)
            }.value
        } catch {
            return ProbeResult(title, false, error.localizedDescription)
        }
    }

    private static func checkAdvancedAdjustments(in root: URL) async -> ProbeResult {
        let title = "Advanced image adjustments"
        let store = ProjectStore(root: root.appendingPathComponent("Advanced Adjustments"))
        do {
            let project = try await store.create(name: "Advanced Adjustment Test", size: ProjectSize(width: 48, height: 32))
            let prepared = try await Task.detached { try RasterIO.prepare(fixture(format: .png)) }.value
            let imported = try await store.importRaster(prepared, into: project)
            let baseline = imported.document.artboards[0]
            var controls = ImageAdjustments()
            controls[.curveGreen25] = 60
            controls.setCurve([
                .init(x: 0, y: 0), .init(x: 0.7, y: 0.82), .init(x: 1, y: 1)
            ], channel: .rgb)
            let renderedBeforeAnchor = controls.renderingSettings
            var green = controls.curve(.green)
            green.insert(.init(x: 0.125, y: 0.125, followsCurve: true), at: 1)
            var marked = controls
            marked.setCurve(green, channel: .green)
            guard marked.renderingSettings == renderedBeforeAnchor else {
                return ProbeResult(title, false, "Adding an untouched curve point changed the render settings.")
            }

            controls[.whitePoint] = 80
            controls[.hslRedHue] = 45

            var changed = imported.document
            changed.artboards[0].objects[0].raster?.adjustments = controls
            let saved = try await store.save(changed, over: imported)
            let reopened = try await store.open(saved.id)
            let edited = reopened.document.artboards[0]
            guard edited.objects.first?.raster?.adjustments == controls else {
                return ProbeResult(title, false, "Saved controls did not reopen.")
            }
            let assets = await store.assetFolder(for: reopened.id)
            let savedControls = controls
            return try await Task.detached {
                let original = try adjustmentSamples(baseline, assets: assets, name: "Original")
                var expected = Set<[UInt8]>()
                for control in [ImageAdjustments.Control.curveGreen25, .whitePoint, .hslRedHue] {
                    var board = baseline
                    var setting = ImageAdjustments()
                    setting[control] = savedControls[control]
                    board.objects[0].raster?.adjustments = setting
                    let sample = try adjustmentSamples(board, assets: assets, name: control.rawValue)
                    guard sample.color != original.color, sample.alpha == original.alpha else {
                        return ProbeResult(title, false, "No color change or alpha differed for \(control.rawValue).")
                    }
                    expected.insert(sample.color)
                }
                let adjusted = try adjustmentSamples(edited, assets: assets, name: "Edited")
                var bypassed = edited
                bypassed.objects[0].raster?.adjustments?.bypassed = true
                let bypass = try adjustmentSamples(bypassed, assets: assets, name: "Bypass")
                let independent = expected.count == 3
                let matches = bypass.color == original.color && bypass.alpha == original.alpha
                let composed = adjusted.color != original.color && adjusted.alpha == original.alpha
                return ProbeResult(title, independent && composed && matches,
                                   "Distinct controls: \(independent). Composed: \(composed). Bypass: \(matches).")
            }.value
        } catch {
            return ProbeResult(title, false, error.localizedDescription)
        }
    }

    private static func checkRasterMask(in root: URL) async -> ProbeResult {
        let title = "Raster mask round-trip"
        let store = ProjectStore(root: root.appendingPathComponent("Raster Mask"))
        do {
            let project = try await store.create(name: "Raster Mask Test", size: ProjectSize(width: 48, height: 32))
            let prepared = try await Task.detached { try RasterIO.prepare(fixture(format: .png)) }.value
            let imported = try await store.importRaster(prepared, into: project)
            let baseline = imported.document.artboards[0]
            let mask = RasterLayerMask(shape: .vertical, position: 30, feather: 60)
            var adjusted = imported.document
            adjusted.artboards[0].objects[0].raster?.layerMask = mask
            let saved = try await store.save(adjusted, over: imported)
            let reopened = try await store.open(saved.id)
            let masked = reopened.document.artboards[0]
            guard masked.objects.first?.raster?.layerMask == mask else {
                return ProbeResult(title, false, "Saved mask did not reopen.")
            }

            var layerInverted = masked
            layerInverted.objects[0].raster?.layerMask?.inverted = true
            let inverted = layerInverted
            var layerBypassed = masked
            layerBypassed.objects[0].raster?.layerMask?.bypassed = true
            let bypassed = layerBypassed
            let assets = await store.assetFolder(for: reopened.id)
            return try await Task.detached {
                let original = try adjustmentSamples(baseline, assets: assets, name: "Original")
                let soft = try adjustmentSamples(masked, assets: assets, name: "Soft Mask")
                let inverse = try adjustmentSamples(inverted, assets: assets, name: "Inverted Mask")
                let disabled = try adjustmentSamples(bypassed, assets: assets, name: "Bypassed Mask")
                let combinedAlpha = Int(soft.color[3]) + Int(inverse.color[3])
                let coverage = original.color[3] == 255 && soft.color[3] > 0 && soft.color[3] < 255
                    && abs(combinedAlpha - 255) <= 3
                let transparency = soft.alpha == 0 && inverse.alpha == 0
                let matches = disabled.color == original.color && disabled.alpha == original.alpha
                let source = try Data(contentsOf: assets.appendingPathComponent(prepared.reference.filename))
                let unchanged = source == prepared.original
                let pass = coverage && transparency && matches && unchanged
                return ProbeResult(title, pass,
                                   "Soft and inverse: \(coverage). Transparency: \(transparency). Bypass: \(matches). Original: \(unchanged).")
            }.value
        } catch {
            return ProbeResult(title, false, error.localizedDescription)
        }
    }

    private static func checkRasterMaskHandles() -> ProbeResult {
        let title = "Raster mask handles"
        var object = CanvasObject(kind: .image, x: 120, y: 80, width: 100, height: 80)
        object.rotation = 37
        object.flippedHorizontally = true
        var raster = RasterReference(id: UUID(), format: .png, width: 200, height: 80,
                                     sha256: String(repeating: "0", count: 64))
        raster.crop.left = 0.5
        let mask = RasterLayerMask(shape: .horizontal)
        raster.layerMask = mask
        object.raster = raster
        let viewport = CanvasViewport(scale: 2, origin: CGPoint(x: 19, y: 43))
        let transform = object.documentTransform
        func delta(from start: CGPoint, to end: CGPoint) -> CGPoint {
            let from = viewport.viewPoint(at: start.applying(transform))
            let to = viewport.viewPoint(at: end.applying(transform))
            return CGPoint(x: to.x - from.x, y: to.y - from.y)
        }

        let handles = RasterMaskHandles(object: object, mask: mask, viewport: viewport)
        let localCenter = CGPoint(x: -50, y: 0)
        let moved = handles.editing(.center, by: delta(from: localCenter, to: .zero))
        let position = moved.raster?.layerMask?.position ?? -1
        let followsSource = abs(position - 75) < 0.0001

        let geometry = RasterMaskGeometry(mask: mask)
        let direction = geometry.movingEnd(to: CGPoint(x: 0.5, y: 0.71))
        let turns = abs((direction.angle ?? 0) - 90) < 0.0001
            && abs(direction.feather - 50) < 0.0001

        let radialMask = RasterLayerMask(shape: .radial)
        let radialGeometry = RasterMaskGeometry(mask: radialMask)
        let center = radialGeometry.movingCenter(to: CGPoint(x: 0.35, y: 0.65))
        let placed = center.centerX == 0.35 && center.centerY == 0.65 && center.position == radialMask.position
        let reversedTip = CGPoint(x: 2 * radialGeometry.center.x - radialGeometry.end.x,
                                  y: radialGeometry.end.y)
        let reversed = radialGeometry.movingEnd(to: reversedTip)
        let softenedTip = CGPoint(x: radialGeometry.end.x,
                                  y: radialGeometry.end.y - radialGeometry.extent / 4)
        let softened = radialGeometry.movingEnd(to: softenedTip)
        let radialControls = reversed.inverted && abs(reversed.position - radialMask.position) < 0.0001
            && abs(softened.feather - 60) < 0.0001 && !softened.inverted

        let legacy = RasterLayerMask(shape: .vertical, position: 30, inverted: true)
        let editable = legacy.editable
        let migration = editable.shape == .linear && editable.angle == -90
            && !editable.inverted && editable.position == 70
        let intoCircle = RadialAspect.editing(0.5, by: CGPoint(x: 0.1, y: 0), relativeTo: 100, circle: 0.5)
        let wider = RadialAspect.editing(1, by: CGPoint(x: 40, y: 0), relativeTo: 100)
        let taller = RadialAspect.editing(1, by: CGPoint(x: 0, y: 40), relativeTo: 100)
        let aspect = intoCircle == 0.5 && wider > 1 && taller < 1
        let pass = followsSource && turns && placed && radialControls && migration && aspect
        return ProbeResult(title, pass,
                           "Source coordinates: \(followsSource). Angle and feather: \(turns). Radial controls: \(placed && radialControls). Legacy direction: \(migration). Aspect: \(aspect).")
    }

    private static func checkRasterLasso(in root: URL) async -> ProbeResult {
        let title = "Raster lasso round-trip"
        let store = ProjectStore(root: root.appendingPathComponent("Raster Lasso"))
        do {
            let project = try await store.create(name: "Raster Lasso Test", size: ProjectSize(width: 48, height: 32))
            let fixture = try await Task.detached { try RasterIO.prepare(Self.fixture(format: .png)) }.value
            let imported = try await store.importRaster(fixture, into: project)
            let points = [
                PathPoint(CGPoint(x: 0.05, y: 0.2)), PathPoint(CGPoint(x: 0.4, y: 0.2)),
                PathPoint(CGPoint(x: 0.4, y: 0.8)), PathPoint(CGPoint(x: 0.05, y: 0.8))
            ]
            var mask = RasterLayerMask(shape: .lasso)
            mask.lasso = RasterLasso(points: points)
            var adjusted = imported.document
            adjusted.artboards[0].objects[0].raster?.layerMask = mask
            let saved = try await store.save(adjusted, over: imported)
            let reopened = try await store.open(saved.id)
            let kept = reopened.document.artboards[0]
            guard kept.objects.first?.raster?.layerMask == mask else {
                return ProbeResult(title, false, "Saved lasso mask did not reopen.")
            }
            var inverted = kept
            inverted.objects[0].raster?.layerMask?.inverted = true
            let hidden = inverted
            let assets = await store.assetFolder(for: reopened.id)
            return try await Task.detached {
                let inside = try adjustmentSamples(kept, assets: assets, name: "Keep")
                let outside = try adjustmentSamples(hidden, assets: assets, name: "Hide")
                let source = try Data(contentsOf: assets.appendingPathComponent(fixture.reference.filename))
                let unchanged = source == fixture.original
                let complementary = inside.color[3] == 255 && outside.color[3] == 0
                    && inside.alpha == 0 && outside.alpha == 0
                return ProbeResult(title, complementary && unchanged,
                                   "Keep and hide: \(complementary). Original: \(unchanged).")
            }.value
        } catch {
            return ProbeResult(title, false, error.localizedDescription)
        }
    }

    private static func checkRasterWand(in root: URL) async -> ProbeResult {
        let title = "Magic Wand and magnetic edges"
        let store = ProjectStore(root: root.appendingPathComponent("Magic Wand"))
        do {
            let project = try await store.create(name: "Wand Test", size: ProjectSize(width: 48, height: 32))
            let fixture = try await Task.detached { try RasterIO.prepare(Self.fixture(format: .png)) }.value
            let imported = try await store.importRaster(fixture, into: project)
            let assets = await store.assetFolder(for: imported.id)
            let image = try RasterIO.image(at: assets.appendingPathComponent(fixture.reference.filename),
                                          reference: fixture.reference, preview: true)
            guard let pixels = RasterSelectionPixels(image: image),
                  let region = pixels.flood(from: PathPoint(CGPoint(x: 0.25, y: 0.5)),
                                            tolerance: 32, crop: RasterCrop()) else {
                return ProbeResult(title, false, "Could not select the red region.")
            }
            var mask = RasterLayerMask(shape: .wand)
            mask.wand = region
            var adjusted = imported.document
            adjusted.artboards[0].objects[0].raster?.layerMask = mask
            let saved = try await store.save(adjusted, over: imported)
            let reopened = try await store.open(saved.id)
            let kept = reopened.document.artboards[0]
            guard kept.objects.first?.raster?.layerMask == mask else {
                return ProbeResult(title, false, "The wand mask did not reopen.")
            }
            var inverted = kept
            inverted.objects[0].raster?.layerMask?.inverted = true
            let hidden = inverted
            return try await Task.detached {
                let inside = try adjustmentSamples(kept, assets: assets, name: "Keep Wand")
                let outside = try adjustmentSamples(hidden, assets: assets, name: "Hide Wand")
                let exports = inside.color[3] == 255 && outside.color[3] == 0
                    && inside.alpha == 0 && outside.alpha == 0
                let pixels = checkSelectionPixels()
                return ProbeResult(title, exports && pixels, "PNG mask: \(exports). Connected regions, add/subtract, outline and edge snap: \(pixels).")
            }.value
        } catch {
            return ProbeResult(title, false, error.localizedDescription)
        }
    }

    private static func checkRasterSelectionClipboard(in root: URL) async -> ProbeResult {
        let title = "Raster selection clipboard"
        let store = ProjectStore(root: root.appendingPathComponent("Raster Clipboard"))
        do {
            let from = try await store.create(name: "Clipboard Source", size: ProjectSize(width: 48, height: 32))
            let prepared = try await Task.detached { try RasterIO.prepare(fixture(format: .png)) }.value
            let imported = try await store.importRaster(prepared, into: from)
            var layer = imported.document.artboards[0].objects[0]
            let points = [
                PathPoint(CGPoint(x: 0, y: 0)), PathPoint(CGPoint(x: 0.42, y: 0)),
                PathPoint(CGPoint(x: 0.42, y: 1)), PathPoint(CGPoint(x: 0, y: 1))
            ]
            let region = RasterSelectionRegion.lasso(RasterLasso(points: points))
            layer.raster?.applySelectionMask(region.mask(inverted: false))
            let clipboard = try await store.rasterSelectionClipboard(for: layer, in: imported)
            let destination = try await store.create(name: "Clipboard Destination", size: ProjectSize(width: 48, height: 32))
            let copy = layer.copy(withID: UUID(), parent: nil, offset: 0)
            var updated = destination.document
            updated.artboards[0].objects.append(copy)
            let saved = try await store.pasteRasterSelection(clipboard, as: copy, into: updated, over: destination)
            let reopened = try await store.open(saved.id)
            let assets = await store.assetFolder(for: reopened.id)
            let board = reopened.document.artboards[0]
            let sample = try adjustmentSamples(board, assets: assets, name: "Paste")
            let paste = board.objects == [copy] && sample.color[3] == 255 && sample.alpha == 0
            return ProbeResult(title, paste && prepared.original == clipboard.original,
                               "Cross-project paste: \(paste). Source bytes: \(prepared.original == clipboard.original).")
        } catch {
            return ProbeResult(title, false, error.localizedDescription)
        }
    }

    private static func checkSelectionPixels() -> Bool {
        guard let context = bitmap(width: 30, height: 12) else { return false }
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.setFillColor(white)
        context.fill(CGRect(x: 0, y: 0, width: 30, height: 12))
        context.setFillColor(black)
        context.fill(CGRect(x: 10, y: 0, width: 10, height: 12))
        guard let image = context.makeImage(), let pixels = RasterSelectionPixels(image: image),
              let region = pixels.flood(from: PathPoint(CGPoint(x: 0.1, y: 0.5)),
                                        tolerance: 32, crop: RasterCrop()) else { return false }
        let rowStart = 6 * region.width
        let inverse = region.inverted(inside: RasterCrop())
        let flips = inverse?.contains(pixel: rowStart + 8) == false && inverse?.contains(pixel: rowStart + 12) == true
        let connected = flips && region.contains(pixel: rowStart + 8)
            && !region.contains(pixel: rowStart + 12) && !region.contains(pixel: rowStart + 25)
        let rightSeed = PathPoint(CGPoint(x: 0.9, y: 0.5))
        guard let right = pixels.flood(from: rightSeed, tolerance: 32, crop: RasterCrop()),
              let both = region.combining(right, mode: .add),
              let remaining = both.combining(region, mode: .subtract) else { return false }
        let combined = both.contains(pixel: rowStart + 8) && both.contains(pixel: rowStart + 25)
            && !both.contains(pixel: rowStart + 12)
        let removed = remaining.bits == right.bits && remaining.combining(right, mode: .subtract) == nil
        let lasso = RasterLasso(points: [
            PathPoint(CGPoint(x: 0.72, y: 0.15)), PathPoint(CGPoint(x: 0.98, y: 0.15)),
            PathPoint(CGPoint(x: 0.98, y: 0.45)), PathPoint(CGPoint(x: 0.72, y: 0.45))
        ])
        guard let rasterized = RasterWandRegion.rasterizing(lasso, width: 30, height: 12),
              let union = RasterSelectionRegion.applying(rasterized, to: .wand(region), mode: .add),
              let cleared = RasterSelectionRegion.applying(rasterized, to: union, mode: .subtract),
              case .wand(let afterLasso) = cleared,
              case .wand(let united) = union else { return false }
        let mixed = united.contains(pixel: 3 * region.width + 25)
            && !united.contains(pixel: 9 * region.width + 25) && afterLasso.bits == region.bits
        let contours = both.closedContours()
        let boundary = !contours.moving.isEmpty && contours.moving.boundingBoxOfPath.width == 1
        let singlePixel = RasterWandRegion(width: 1, height: 1, bits: Data([1])).closedContours()
        let stableDetails = singlePixel.moving.isEmpty && !singlePixel.small.isEmpty
        let point = PathPoint(CGPoint(x: 0.26, y: 0.5))
        let snapped = pixels.snap(point, radiusX: 0.17, radiusY: 0.2)
        let edge = snapped.x > point.x && abs(snapped.x - (1.0 / 3.0)) < 0.068
        return connected && edge && combined && removed && boundary && stableDetails && mixed
    }

    private static func adjustmentSamples(
        _ artboard: Artboard, assets: URL, name: String
    ) throws -> (color: [UInt8], alpha: UInt8) {
        let url = try RasterIO.export(artboard, from: assets, options: RasterExportOptions(), name: name)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let image = try decode(url)
        let color = try pixel(in: image, x: 16, y: 16)
        let transparent = try pixel(in: image, x: 32, y: 16)
        return (color, transparent[3])
    }

    @MainActor
    private static func checkCropEdges() -> ProbeResult {
        let title = "Raster crop edges"
        var object = CanvasObject(kind: .image, x: 120, y: 80, width: 100, height: 80)
        object.rotation = 37
        object.flippedHorizontally = true
        object.flippedVertically = true
        object.raster = RasterReference(id: UUID(), format: .png, width: 100, height: 80,
                                        sha256: String(repeating: "0", count: 64))
        let viewport = CanvasViewport(scale: 2, origin: CGPoint(x: 19, y: 43))
        let handles = RasterCropHandles(object: object, viewport: viewport)
        let fixtures: [(RasterCropHandles.Edge, CGPoint, CGPoint, CGPoint, RasterCrop)] = [
            (.left, CGPoint(x: -50, y: 0), CGPoint(x: -25, y: 0), CGPoint(x: 50, y: 0), RasterCrop(left: 0.25)),
            (.right, CGPoint(x: 50, y: 0), CGPoint(x: 25, y: 0), CGPoint(x: -50, y: 0), RasterCrop(right: 0.25)),
            (.top, CGPoint(x: 0, y: -40), CGPoint(x: 0, y: -20), CGPoint(x: 0, y: 40), RasterCrop(top: 0.25)),
            (.bottom, CGPoint(x: 0, y: 40), CGPoint(x: 0, y: 20), CGPoint(x: 0, y: -40), RasterCrop(bottom: 0.25))
        ]

        func screen(_ point: CGPoint, on layer: CanvasObject) -> CGPoint {
            viewport.viewPoint(at: point.applying(layer.documentTransform))
        }
        for (edge, from, to, opposite, expected) in fixtures {
            let start = screen(from, on: object)
            let end = screen(to, on: object)
            let delta = CGPoint(x: end.x - start.x, y: end.y - start.y)
            guard handles.target(at: start) == .edge(edge),
                  let crop = handles.crop(moving: .edge(edge), by: delta),
                  abs(crop.left - expected.left) < 0.000_001,
                  abs(crop.right - expected.right) < 0.000_001,
                  abs(crop.top - expected.top) < 0.000_001,
                  abs(crop.bottom - expected.bottom) < 0.000_001,
                  let cropped = object.cropped(to: crop) else {
                return ProbeResult(title, false, "Hit testing or crop fractions did not match.")
            }

            let scaledOpposite = CGPoint(x: opposite.x * CGFloat(cropped.width / object.width),
                                         y: opposite.y * CGFloat(cropped.height / object.height))
            let before = screen(opposite, on: object)
            let after = screen(scaledOpposite, on: cropped)
            guard hypot(before.x - after.x, before.y - after.y) < 0.000_001 else {
                return ProbeResult(title, false, "The opposite edge moved.")
            }
        }

        let start = screen(CGPoint(x: -50, y: -40), on: object)
        let destination = screen(CGPoint(x: -25, y: -20), on: object)
        let delta = CGPoint(x: destination.x - start.x, y: destination.y - start.y)
        let corner = RasterCropHandles.Handle.corner(horizontal: .left, vertical: .top)
        guard handles.target(at: start) == corner,
              let crop = handles.crop(moving: corner, by: delta),
              abs(crop.left - 0.25) < 0.000_001, abs(crop.top - 0.25) < 0.000_001,
              crop.right == 0, crop.bottom == 0 else {
            return ProbeResult(title, false, "The corner did not trim both adjoining edges.")
        }

        return ProbeResult(title, true, "Edges and corners crop after rotation and reflection.")
    }

    static func fixture(format: RasterFormat, orientation: Int = 1) throws -> Data {
        guard let context = bitmap(width: 32, height: 16) else { throw RasterError.encodingFailed }
        context.clear(CGRect(x: 0, y: 0, width: 32, height: 16))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let data = NSMutableData()
        guard let image = context.makeImage(), let writer = CGImageDestinationCreateWithData(
            data, format.contentType.identifier as CFString, 1, nil
        ) else { throw RasterError.encodingFailed }
        CGImageDestinationAddImage(writer, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw RasterError.encodingFailed }
        return data as Data
    }

    private static func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: SceneRenderer.colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func decode(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw RasterError.invalidImage }
        return image
    }

    static func pixel(in image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        guard let sample = image.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)),
              let context = bitmap(width: 1, height: 1),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { throw RasterError.invalidImage }
        context.setBlendMode(.copy)
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(UnsafeBufferPointer(start: bytes, count: 4))
    }
}
