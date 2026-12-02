import CoreGraphics
import Foundation
import ImageIO

enum ArtboardChecks {
    static func run() async -> ProbeResult {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CurvaArtboardCheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        do {
            let first = try await store.create(name: "Artboards")
            var document = first.document
            var board = Artboard(id: UUID(), width: 96, height: 72, name: "Style Test")
            board.objects = styledObjects()
            document.artboards.append(board)
            let added = try await store.save(document, over: first)
            let raster = try await Task.detached {
                try RasterIO.prepare(RasterChecks.fixture(format: .png))
            }.value
            let imported = try await store.importRaster(raster, into: added, artboardID: board.id)
            var artwork = imported.document
            let index = artwork.artboardIndex(for: board.id)
            guard artwork.artboards[0].objects.isEmpty,
                  artwork.artboards[index].objects.last?.raster == raster.reference else {
                return ProbeResult("Artboard styles", false, "Image import did not target the active artboard.")
            }
            artwork.artboards[index].objects[board.objects.count].hidden = true
            let saved = try await store.save(artwork, over: imported)
            let opened = try await store.open(saved.id)
            guard opened.document.artboards == artwork.artboards else {
                return ProbeResult("Artboard styles", false, "Saved artboards or appearance settings did not round-trip.")
            }

            let snapshot = opened.document.artboards[index]
            let assets = await store.assetFolder(for: saved.id)
            return try await Task.detached { try inspectExport(snapshot, assets: assets) }.value
        } catch {
            return ProbeResult("Artboard styles", false, error.localizedDescription)
        }
    }

    private static func styledObjects() -> [CanvasObject] {
        var gradient = CanvasObject(kind: .rectangle, x: 8, y: 8, width: 80, height: 28)
        gradient.style = LayerStyle(fill: .linear, stroke: ShapeStroke(width: 2, dash: 8, gap: 8))

        var base = CanvasObject(kind: .rectangle, x: 8, y: 44, width: 80, height: 20)
        base.color = .orange

        var blend = CanvasObject(kind: .rectangle, x: 48, y: 44, width: 40, height: 20)
        blend.style = LayerStyle(opacity: 0.5, blend: .multiply)
        return [gradient, base, blend]
    }

    private static func inspectExport(_ board: Artboard, assets: URL) throws -> ProbeResult {
        let url = try RasterIO.export(board, from: assets, options: RasterExportOptions(), name: "Artboard")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == board.width, image.height == board.height else {
            return ProbeResult("Artboard styles", false, "The export did not have the selected artboard dimensions.")
        }

        let blue = try RasterChecks.pixel(in: image, x: 12, y: 22)
        let orange = try RasterChecks.pixel(in: image, x: 84, y: 22)
        let gradient = Int(blue[2]) - Int(blue[0]) > 60 && Int(orange[0]) - Int(orange[2]) > 60
        let dash = try RasterChecks.pixel(in: image, x: 12, y: 8)
        let gap = try RasterChecks.pixel(in: image, x: 20, y: 8)
        let dashed = dash[0] < 80 && dash[1] < 80 && dash[2] < 80 && gap[2] > 130
        let base = try RasterChecks.pixel(in: image, x: 24, y: 50)
        let mixed = try RasterChecks.pixel(in: image, x: 68, y: 50)
        let blended = (60...210).contains(Int(mixed[0])) && base[0] > 230 && mixed[2] < 28 && mixed[3] == 255
        return ProbeResult(
            "Artboard styles", gradient && dashed && blended,
            "Import and two artboards reopened. Linear gradient: \(gradient). Dashed stroke: \(dashed). Multiply at 50%: \(blended)."
        )
    }
}
