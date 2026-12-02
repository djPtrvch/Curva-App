import CoreGraphics
import Foundation
import ImageIO

enum CoverChecks {
    static func run() async -> ProbeResult {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CurvaCoverCheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        let name = "Cover Check"

        do {
            let album = try ProjectDocument(name: name)
            let size = ProjectSize(width: 180, height: 120)
            guard album.artboards[0].width == 3000, album.artboards[0].height == 3000,
                  !ProjectSize(width: 0, height: 120).isValid,
                  !ProjectSize(width: 16_384, height: 16_384).isValid else {
                return ProbeResult("Cover composition", false, "Template size or custom-size validation did not match.")
            }

            let project = try await store.create(name: name, size: size)
            let prepared = try await Task.detached {
                try RasterIO.prepare(RasterChecks.fixture(format: .png))
            }.value
            let photo = try await store.importRaster(prepared, into: project)
            let encoded = try JSONEncoder().encode(photo.document)
            guard var legacy = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
                return ProbeResult("Cover composition", false, "Could not prepare the previous document schema.")
            }
            legacy["schemaVersion"] = 3
            let earlierData = try JSONSerialization.data(withJSONObject: legacy)
            var artwork = try ProjectDocument.decode(contents: earlierData, version: 3)
            guard artwork == photo.document else {
                return ProbeResult("Cover composition", false, "The v3 image layer did not survive migration.")
            }
            var title = CanvasObject(kind: .text, x: 8, y: 5, width: 160, height: 35)
            title.color = .graphite
            title.text = TextSettings(content: "CURVA", size: 22, typeface: .serif, alignment: .center)
            var shape = CanvasObject(kind: .rectangle, x: 6, y: 90, width: 36, height: 21)
            shape.color = .green
            artwork.artboards[0].objects += [shape, title]
            _ = try await store.save(artwork, over: photo)
            let reopened = try await store.open(project.id)
            let page = reopened.document.artboards[0]
            guard page.width == size.width, page.height == size.height, page.objects == artwork.artboards[0].objects else {
                return ProbeResult("Cover composition", false, "Custom size, layers or editable text did not reopen.")
            }

            let originals = await store.assetFolder(for: project.id)
            return try await Task.detached {
                try checkRenderedCover(page, assets: originals)
            }.value
        } catch {
            return ProbeResult("Cover composition", false, error.localizedDescription)
        }
    }

    private static func checkRenderedCover(_ page: Artboard, assets: URL) throws -> ProbeResult {
        let url = try RasterIO.export(page, from: assets, options: RasterExportOptions(), name: "Cover Check")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == page.width, image.height == page.height else {
            return ProbeResult("Cover composition", false, "The exported PNG did not have the custom size.")
        }

        let text = try containsColor(in: image, rect: CGRect(x: 40, y: 4, width: 100, height: 33)) {
            $0 < 90 && $1 < 90 && $2 < 90 && $3 > 180
        }
        let photo = try containsColor(in: image, rect: CGRect(x: 75, y: 53, width: 14, height: 11)) {
            $0 > 180 && $1 < 85 && $2 < 85 && $3 > 180
        }
        let shape = try containsColor(in: image, rect: CGRect(x: 8, y: 93, width: 20, height: 12)) {
            $0 < 100 && $1 > 140 && $2 < 145 && $3 > 180
        }
        let clear = try containsColor(in: image, rect: CGRect(x: 170, y: 100, width: 8, height: 8)) {
            _, _, _, alpha in alpha == 0
        }
        return ProbeResult(
            "Cover composition", text && photo && shape && clear,
            "Custom size and saved layers match. Text: \(text). Photo: \(photo). Shape: \(shape). Transparency: \(clear)."
        )
    }

    private static func containsColor(
        in image: CGImage, rect: CGRect, matching: (UInt8, UInt8, UInt8, UInt8) -> Bool
    ) throws -> Bool {
        guard let sample = image.cropping(to: rect),
              let context = CGContext(
                data: nil, width: sample.width, height: sample.height,
                bitsPerComponent: 8, bytesPerRow: sample.width * 4, space: SceneRenderer.colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw RasterError.invalidImage
        }
        context.setBlendMode(.copy)
        context.draw(sample, in: CGRect(origin: .zero, size: rect.size))
        for offset in stride(from: 0, to: sample.width * sample.height * 4, by: 4) {
            if matching(bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3]) {
                return true
            }
        }
        return false
    }
}
