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
        return [orientation, roundTrip, adjustments, crop]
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
