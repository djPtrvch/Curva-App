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
        return [orientation, roundTrip]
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
