import CoreGraphics
import Foundation

enum KnifeChecks {
    static func run() -> ProbeResult {
        let name = "Vector knife"
        do {
            try cutClosed()
            try cutOpen()
            return ProbeResult(name, true, "Closed parts meet at the cut, holes survive, open curves remain editable, and incomplete cuts leave the document intact.")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    private static func cutClosed() throws {
        var document = try ProjectDocument(name: "Knife compound path")
        let rectangle = CanvasObject(kind: .rectangle, x: 30, y: 30, width: 100, height: 100)
        let hole = CanvasObject(kind: .ellipse, x: 65, y: 65, width: 30, height: 30)
        document.artboards[0].objects = [rectangle, hole]
        _ = try document.artboards[0].applyBoolean(.subtract, to: [rectangle.id, hole.id])
        let original = document.artboards[0]
        let partial = VectorKnife(start: CGPoint(x: 80, y: 20), end: CGPoint(x: 80, y: 50))
        let tangent = VectorKnife(start: CGPoint(x: 30, y: 20), end: CGPoint(x: 30, y: 150))
        guard !partial.apply(to: &document.artboards[0], objectID: rectangle.id),
              !tangent.apply(to: &document.artboards[0], objectID: rectangle.id),
              document.artboards[0] == original else {
            throw Failure("A partial or tangent cut changed the original shape.")
        }

        let knife = VectorKnife(start: CGPoint(x: 80, y: 20), end: CGPoint(x: 80, y: 150))
        guard knife.apply(to: &document.artboards[0], objectID: rectangle.id) else {
            throw Failure("The knife did not cut the compound contour.")
        }
        let parts = document.artboards[0].objects
        guard parts.count == 2, parts.allSatisfy({ $0.vectorPath?.closed == true }),
              parts.allSatisfy({ !$0.documentPath.contains(CGPoint(x: 80, y: 80), using: .winding) }),
              parts.contains(where: { $0.documentPath.contains(CGPoint(x: 79.99, y: 40), using: .winding) }),
              parts.contains(where: { $0.documentPath.contains(CGPoint(x: 80.01, y: 40), using: .winding) }) else {
            throw Failure("The cut introduced a gap or filled the hole.")
        }
        let bytes = try JSONEncoder().encode(document)
        let reopened = try ProjectDocument.decode(contents: bytes, version: ProjectDocument.currentSchema)
        guard reopened == document else {
            throw Failure("Cut pieces changed when reopened.")
        }
    }

    private static func cutOpen() throws {
        let start = PathNode(anchor: CGPoint(x: 30, y: 80), tangent: CGPoint(x: 30, y: -25))
        let end = PathNode(anchor: CGPoint(x: 130, y: 80), tangent: CGPoint(x: 30, y: 25))
        guard var curve = VectorPath.object(nodes: [start, end], closed: false) else {
            throw Failure("Could not construct an open curve.")
        }
        curve.style = LayerStyle(fill: .none, stroke: ShapeStroke(width: 8, endMarker: .sharpArrow))
        var board = try ProjectDocument(name: "Knife open curve").artboards[0]
        board.objects = [curve]
        let knife = VectorKnife(start: CGPoint(x: 80, y: 20), end: CGPoint(x: 80, y: 130))
        guard knife.apply(to: &board, objectID: curve.id), board.objects.count == 2,
              board.objects.allSatisfy({ $0.vectorPath?.closed == false }),
              board.objects.allSatisfy({ $0.vectorPath?.nodes.contains(where: {
                  $0.incoming != nil || $0.outgoing != nil
              }) == true }) else {
            throw Failure("The cut did not retain two editable cubic segments.")
        }
        let tips = board.objects.flatMap { object in
            guard let nodes = object.vectorPath?.nodes, let first = nodes.first, let last = nodes.last else {
                return [CGPoint]()
            }
            return [first, last].map { node in
                VectorPath.position(node.anchor.cgPoint, in: object.localFrame).applying(object.documentTransform)
            }
        }
        guard tips.filter({ abs($0.x - 80) < 0.001 && abs($0.y - 61.25) < 0.001 }).count == 2,
              board.objects.flatMap({ $0.strokeMarkers(for: $0.style?.stroke ?? ShapeStroke()) }).count == 1 else {
            throw Failure("The cut moved the endpoints or duplicated the arrow.")
        }
    }

    private struct Failure: LocalizedError {
        let message: String

        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
