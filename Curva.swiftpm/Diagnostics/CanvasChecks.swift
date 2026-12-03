import CoreGraphics
import Foundation

enum CanvasChecks {
    static func geometry() -> ProbeResult {
        var viewport = CanvasViewport()
        viewport.fit(artboard: CGSize(width: 3000, height: 3000), in: CGSize(width: 800, height: 600))
        let touch = CGPoint(x: 170, y: 220)
        let documentPoint = viewport.documentPoint(at: touch)
        viewport.zoom(by: 1.8, around: touch)
        let afterZoom = viewport.viewPoint(at: documentPoint)
        let anchorStable = abs(afterZoom.x - touch.x) < 0.0001 && abs(afterZoom.y - touch.y) < 0.0001

        var rect = CanvasObject(kind: .rectangle, x: 60, y: 80, width: 200, height: 60)
        rect.rotation = 90
        let rotatedHit = rect.contains(CGPoint(x: 160, y: 195), lineTolerance: 0)
            && !rect.contains(CGPoint(x: 245, y: 110), lineTolerance: 0)

        var line = CanvasObject(kind: .line, x: 0, y: 0, width: 100, height: 100)
        line.flippedHorizontally = true
        let flippedHit = line.contains(CGPoint(x: 25, y: 75), lineTolerance: 10)
            && !line.contains(CGPoint(x: 25, y: 25), lineTolerance: 10)
        let boundedPan = checksPanBounds()
        let passed = anchorStable && rotatedHit && flippedHit && boundedPan
        return ProbeResult(
            "Canvas geometry", passed,
            "Zoom anchor: \(anchorStable). Rotated hit: \(rotatedHit). Flipped line hit: \(flippedHit). Two-finger navigation: \(boundedPan)."
        )
    }

    static func selectionHits() -> ProbeResult {
        let filled = CanvasObject(kind: .rectangle, x: 40, y: 40, width: 100, height: 80)
        var line = CanvasObject(kind: .line, x: 30, y: 30, width: 100, height: 100)
        line.style = LayerStyle(fill: .none, stroke: ShapeStroke(width: 2))
        var oval = CanvasObject(kind: .ellipse, x: 170, y: 40, width: 80, height: 80)
        oval.style = LayerStyle(fill: .none, stroke: ShapeStroke(width: 2))
        let hierarchy = LayerHierarchy([filled, line, oval])
        let exactBeforeNearby = hierarchy.canvasObject(at: CGPoint(x: 70, y: 74), in: nil, tolerance: 10)?.id == filled.id
        let frontStroke = hierarchy.canvasObject(at: CGPoint(x: 55, y: 55), in: nil, tolerance: 10)?.id == line.id
        let fillEdge = hierarchy.canvasObject(at: CGPoint(x: 147, y: 70), in: nil, tolerance: 10)?.id == filled.id
        let emptyInterior = hierarchy.canvasObject(at: CGPoint(x: 210, y: 80), in: nil, tolerance: 10)?.id == oval.id
        let beyondOval = hierarchy.canvasObject(at: CGPoint(x: 245, y: 43), in: nil, tolerance: 0) == nil
        let passed = exactBeforeNearby && frontStroke && fillEdge && emptyInterior && beyondOval
        return ProbeResult("Canvas object selection", passed,
                           "Exact fill before nearby stroke: \(exactBeforeNearby). Front stroke: \(frontStroke). Fill edge: \(fillEdge). Unfilled interior and oval boundary: \(emptyInterior && beyondOval).")
    }

    private static func checksPanBounds() -> Bool {
        let board = CGSize(width: 1000, height: 300)
        let view = CGSize(width: 800, height: 600)
        var viewport = CanvasViewport(scale: 0.5, origin: CGPoint(x: -50, y: 440))
        viewport.constrain(artboard: board, in: view)
        let panningAtFit = viewport.origin == CGPoint(x: -50, y: 440)

        viewport.scale = 3
        viewport.origin = CGPoint(x: -5000, y: 950)
        viewport.constrain(artboard: board, in: view)
        let recoverable = viewport.origin == CGPoint(x: -2956, y: 556)
        return panningAtFit && recoverable && checksCombinedGesture()
    }

    private static func checksCombinedGesture() -> Bool {
        let first = CanvasNavigationSample(first: CGPoint(x: 100, y: 160), second: CGPoint(x: 200, y: 160))
        let moved = CanvasNavigationSample(first: CGPoint(x: 115, y: 175), second: CGPoint(x: 245, y: 175))
        var viewport = CanvasViewport()
        let anchor = viewport.documentPoint(at: first.center)
        viewport.navigate(from: first, to: moved)
        let position = viewport.viewPoint(at: anchor)
        return abs(viewport.scale - 1.3) < 0.0001
            && abs(position.x - moved.center.x) < 0.0001
            && abs(position.y - moved.center.y) < 0.0001
    }

    static func migration() -> ProbeResult {
        let documentID = UUID()
        let artboardID = UUID()
        let legacy = """
        {
          "schemaVersion": 1,
          "id": "\(documentID)",
          "name": "Foundation Cover",
          "createdAt": 500,
          "modifiedAt": 600,
          "artboards": [{"id": "\(artboardID)", "width": 3000, "height": 3000}]
        }
        """

        do {
            var document = try ProjectDocument.decode(contents: Data(legacy.utf8), version: 1)
            try document.validate()
            guard document.id == documentID, document.artboards.first?.id == artboardID,
                  document.artboards.first?.objects.isEmpty == true, document.artboards.first?.width == 3000,
                  document.name == "Foundation Cover",
                  document.createdAt.timeIntervalSinceReferenceDate == 500,
                  document.modifiedAt.timeIntervalSinceReferenceDate == 600 else {
                return ProbeResult("Foundation migration", false, "Original data did not survive migration.")
            }
            document.artboards[0].objects.append(
                CanvasObject(kind: .ellipse, x: 200, y: 300, width: 640, height: 480)
            )
            let migratedV11 = try checksV11Gradient()
            var text = CanvasObject(kind: .text, x: 100, y: 120, width: 240, height: 320)
            text.text = TextSettings(content: "A paragraph", alignment: .justified)
            document.artboards[0].objects.append(text)
            let encoded = try JSONEncoder().encode(document)
            let decoded = try ProjectDocument.decode(contents: encoded, version: ProjectDocument.currentSchema)
            try decoded.validate()
            let passed = document == decoded && migratedV11
            return ProbeResult("Foundation migration", passed,
                               "v1 migration, v11 gradient preservation, and justified text round-trip.")
        } catch {
            return ProbeResult("Foundation migration", false, error.localizedDescription)
        }
    }

    private static func checksV11Gradient() throws -> Bool {
        var document = try ProjectDocument(name: "v11 two-stop gradient")
        var rectangle = CanvasObject(kind: .rectangle, x: 0, y: 0, width: 80, height: 80)
        rectangle.style = LayerStyle(fill: .linear)
        document.artboards[0].objects = [rectangle]
        let current = try JSONEncoder().encode(document)
        guard var legacy = try JSONSerialization.jsonObject(with: current) as? [String: Any] else { return false }
        legacy["schemaVersion"] = 11
        let data = try JSONSerialization.data(withJSONObject: legacy)
        let updated = try ProjectDocument.decode(contents: data, version: 11)
        try updated.validate()
        return updated == document && updated.artboards[0].objects[0].style?.gradient.resolvedStops.count == 2
    }
}
