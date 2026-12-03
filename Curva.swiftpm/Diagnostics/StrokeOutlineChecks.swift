import CoreGraphics
import Foundation

enum StrokeOutlineChecks {
    static func run() -> ProbeResult {
        let name = "Editable stroke outline"
        do {
            try checkPlacement()
            try checkDashAndMarkers()
            try checkFilledLayer()
            try checkSecondaryStroke()
            return ProbeResult(name, true, "Three placements, dashes, brush profile, single-rim secondary stroke, shared opacity, and reopen.")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    private static func checkSecondaryStroke() throws {
        var source = CanvasObject(kind: .rectangle, x: 40, y: 40, width: 100, height: 60)
        source.style = LayerStyle(stroke: ShapeStroke(width: 8))
        var board = Artboard(id: UUID(), width: 200, height: 150)
        board.objects = [source]
        guard let id = board.outlineStroke(source.id),
              var band = board.objects.first(where: { $0.id == id }), band.isStrokeOutline == true else {
            throw Failure("Could not create a named stroke outline.")
        }

        let points = [
            CGPoint(x: 35.5, y: 70.5), CGPoint(x: 36.5, y: 70.5),
            CGPoint(x: 43.5, y: 70.5), CGPoint(x: 44.5, y: 70.5)
        ]
        let cases: [(StrokePlacement, [Bool])] = [
            (.inside, [false, false, true, false]),
            (.outside, [true, false, false, false]),
            (.center, [true, true, true, true])
        ]
        let blue = RGBA(red: 0, green: 0, blue: 1, alpha: 1)
        let red = RGBA(red: 1, green: 0, blue: 0, alpha: 1)
        // Emulate a saved outline from before the provenance flag was added.
        band.isStrokeOutline = nil
        for (placement, expected) in cases {
            band.style = LayerStyle(stroke: ShapeStroke(width: 2, placement: placement, customColor: blue),
                                    customFill: red)
            board.objects = [band]
            let actual = points.map { point in
                (SceneRenderer.sample(board, at: point, images: [:])?.blue ?? 0) > 0.8
            }
            guard actual == expected else {
                throw Failure("The \(placement.rawValue) secondary stroke painted the wrong rim.")
            }
            if placement != .center {
                let ink = band.strokeCenterline(for: band.documentPath, placement: placement)
                let area = band.style?.stroke.placedOutline(for: band.documentPath, centerline: ink)
                guard points.map({ area?.contains($0) == true }) == expected else {
                    throw Failure("The \(placement.rawValue) rim geometry differs from the renderer.")
                }
            }
        }
    }

    private static func checkPlacement() throws {
        var rectangle = CanvasObject(kind: .rectangle, x: 40, y: 40, width: 100, height: 60)
        rectangle.rotation = 25
        rectangle.flippedHorizontally = true
        let cases: [(StrokePlacement, Bool, Bool)] = [
            (.inside, true, false), (.center, true, true), (.outside, false, true)
        ]
        let localSamples = [CGPoint(x: 0, y: 28), CGPoint(x: 0, y: 32), .zero]
        let samples = localSamples.map { $0.applying(rectangle.documentTransform) }
        for (placement, inside, outside) in cases {
            rectangle.style = LayerStyle(fill: .none, stroke: ShapeStroke(width: 8, placement: placement))
            var board = try ProjectDocument(name: "Stroke placement").artboards[0]
            board.objects = [rectangle]
            let id = board.outlineStroke(rectangle.id)
            guard id == rectangle.id, board.objects.count == 1, let ink = board.objects.first,
                  ink.vectorPath?.contours.count == 2, ink.style?.stroke.width == 0,
                  samples.map({ ink.documentPath.contains($0, using: .winding) }) == [inside, outside, false] else {
                throw Failure("Incorrect outline for \(placement.rawValue) stroke.")
            }
        }
    }

    private static func checkDashAndMarkers() throws {
        let start = PathNode(anchor: CGPoint(x: 30, y: 40))
        let end = PathNode(anchor: CGPoint(x: 130, y: 40))
        guard var line = VectorPath.object(nodes: [start, end], closed: false) else {
            throw Failure("Could not construct an open path.")
        }
        line.style = LayerStyle(fill: .none, stroke: ShapeStroke(width: 8, dash: 10, gap: 10, cap: .butt))
        guard let dashed = line.outlinedStroke(), dashed.vectorPath?.closed == true,
              dashed.documentPath.contains(CGPoint(x: 35, y: 40), using: .winding),
              !dashed.documentPath.contains(CGPoint(x: 45, y: 40), using: .winding) else {
            throw Failure("The outline changed the dash and gap pattern.")
        }

        line.style = LayerStyle(fill: .none, stroke: ShapeStroke(width: 10, endMarker: .ring, profile: .tapered))
        guard let brush = line.outlinedStroke(),
              brush.documentPath.contains(CGPoint(x: 50, y: 40), using: .winding),
              brush.documentPath.contains(CGPoint(x: 130, y: 55), using: .winding),
              !brush.documentPath.contains(CGPoint(x: 130, y: 40), using: .winding) else {
            throw Failure("The brush profile or ring hole was lost.")
        }
    }

    private static func checkFilledLayer() throws {
        var shape = CanvasObject(kind: .rectangle, x: 40, y: 40, width: 100, height: 60)
        shape.style = LayerStyle(opacity: 0.5, stroke: ShapeStroke(color: .orange, width: 8))
        var document = try ProjectDocument(name: "Filled stroke outline")
        document.artboards[0].objects = [shape]
        let before = document.artboards[0]
        let id = document.artboards[0].outlineStroke(shape.id)
        let after = document.artboards[0]
        let hierarchy = LayerHierarchy(after.objects)
        let group = hierarchy.directChildren(of: nil).first
        let children = group.map { hierarchy.directChildren(of: $0.id) } ?? []
        guard group?.kind == .group, group?.style?.opacity == 0.5,
              children.count == 2, children[0].id == shape.id, children[0].style?.stroke.width == 0,
              children[1].id == id, children[1].kind == .path, children[1].color == .orange else {
            throw Failure("The fill and stroke did not retain their stacking and composite opacity.")
        }
        let samples = [CGPoint(x: 90.5, y: 42.5), CGPoint(x: 90.5, y: 70.5)]
        for point in samples {
            guard let original = SceneRenderer.sample(before, at: point, images: [:]),
                  SceneRenderer.sample(after, at: point, images: [:]) == original else {
                throw Failure("Outlining changed an interior pixel of the fill or stroke.")
            }
        }
        let bytes = try JSONEncoder().encode(document)
        let reopened = try ProjectDocument.decode(contents: bytes, version: ProjectDocument.currentSchema)
        guard reopened == document else {
            throw Failure("The outlined stroke changed when reopened.")
        }
    }

    private struct Failure: LocalizedError {
        let message: String

        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
