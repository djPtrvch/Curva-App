import CoreGraphics
import Foundation

enum PathWarpChecks {
    static func run() -> ProbeResult {
        let name = "Editable path warp"
        do {
            try shapeAndSave()
            try curvedPath()
            try compoundHole()
            return ProbeResult(name, true,
                               "Corner movement, fold rejection, adaptive Bézier subdivision, compound hole, and reopening.")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    private static func shapeAndSave() throws {
        var shape = CanvasObject(kind: .rectangle, x: 40, y: 40, width: 100, height: 80)
        shape.style = LayerStyle(opacity: 0.75, stroke: ShapeStroke(width: 4))
        let topRight = CGPoint(x: 140, y: 40)
        let expected = CGPoint(x: 180, y: 60)
        guard let cage = PathWarp(object: shape), cage.target(at: topRight, scale: 1) == 1,
              cage.moving(1, by: CGPoint(x: -120, y: 0)) == nil,
              let changed = cage.moving(1, by: CGPoint(x: 40, y: 20)),
              let warped = changed.object(), warped.id == shape.id, warped.style == shape.style,
              let path = warped.vectorPath, path.closed, path.nodeCount == 4 else {
            throw Failure("A rectangle could not warp into an editable quadrilateral.")
        }
        let anchors = path.nodes.map { node in
            VectorPath.position(node.anchor.cgPoint, in: warped.localFrame).applying(warped.documentTransform)
        }
        guard anchors.contains(where: { hypot($0.x - expected.x, $0.y - expected.y) < 0.001 }),
              anchors.contains(where: { hypot($0.x - 40, $0.y - 120) < 0.001 }) else {
            throw Failure("The moved corner or the fixed corner is out of position.")
        }

        var document = try ProjectDocument(name: "Warped path")
        document.artboards[0].objects = [shape]
        guard document.artboards[0].applyWarp(from: shape, to: warped),
              !document.artboards[0].applyWarp(from: shape, to: warped) else {
            throw Failure("Warp did not replace the original layer atomically.")
        }
        let data = try JSONEncoder().encode(document)
        let reopened = try ProjectDocument.decode(contents: data, version: ProjectDocument.currentSchema)
        guard reopened == document else {
            throw Failure("The warp changed after reopening.")
        }
    }

    private static func curvedPath() throws {
        var start = PathNode(anchor: CGPoint(x: 0, y: 0))
        var end = PathNode(anchor: CGPoint(x: 100, y: 100))
        start.outgoing = PathPoint(CGPoint(x: 0, y: 100))
        end.incoming = PathPoint(CGPoint(x: 100, y: 0))
        guard let curve = VectorPath.object(nodes: [start, end], closed: false),
              let cage = PathWarp(object: curve),
              let changed = cage.moving(1, by: CGPoint(x: 40, y: 0)),
              let warped = changed.object(), let path = warped.vectorPath,
              !path.closed, path.nodeCount > 2 else {
            throw Failure("The nonlinear warp did not subdivide a curved segment.")
        }
        let anchors = path.nodes.map { node in
            VectorPath.position(node.anchor.cgPoint, in: warped.localFrame).applying(warped.documentTransform)
        }
        guard anchors.contains(where: { hypot($0.x - 60, $0.y - 50) < 0.001 }) else {
            throw Failure("The warped midpoint differs from the bilinear map.")
        }
    }

    private static func compoundHole() throws {
        let rectangle = CanvasObject(kind: .rectangle, x: 40, y: 40, width: 100, height: 80)
        let ellipse = CanvasObject(kind: .ellipse, x: 70, y: 65, width: 40, height: 30)
        var board = try ProjectDocument(name: "Warped hole").artboards[0]
        board.objects = [rectangle, ellipse]
        _ = try board.applyBoolean(.subtract, to: [rectangle.id, ellipse.id])
        guard let object = board.objects.first, let cage = PathWarp(object: object),
              let changed = cage.moving(1, by: CGPoint(x: 40, y: 20)), let warped = changed.object(),
              warped.vectorPath?.contours.count == 2,
              !warped.documentPath.contains(CGPoint(x: 100, y: 85), using: .winding),
              warped.documentPath.contains(CGPoint(x: 55, y: 90), using: .winding) else {
            throw Failure("The warped outline lost the hole or the surrounding fill.")
        }
    }

    private struct Failure: LocalizedError {
        let message: String

        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
