import CoreGraphics
import Foundation

enum BooleanGeometryChecks {
    static func run() -> ProbeResult {
        let name = "Editable boolean geometry"
        do {
            try checkOperations()
            try checkCompoundPath()
            try checkBoundaryCases()
            try checkSelfIntersection()
            return ProbeResult(name, true,
                               "Four operations, grouped transforms, editable holes, save round-trip, edge contact, self-intersection and locked layers.")
        } catch {
            return ProbeResult(name, false, error.localizedDescription)
        }
    }

    private static func checkOperations() throws {
        let lower = CanvasObject(kind: .rectangle, x: 0, y: 0, width: 20, height: 20)
        let upper = CanvasObject(kind: .rectangle, x: 10, y: 0, width: 20, height: 20)
        let ids: Set<UUID> = [upper.id, lower.id]
        let samples = [5, 15, 25].map { CGPoint(x: CGFloat($0), y: 10) }
        let cases: [(BooleanOperation, [Bool])] = [
            (.union, [true, true, true]),
            (.subtract, [true, false, false]),
            (.intersect, [false, true, false]),
            (.xor, [true, false, true])
        ]
        for (operation, expected) in cases {
            var board = try ProjectDocument(name: "Boolean operation").artboards[0]
            board.objects = [lower, upper]
            let resultID = try board.applyBoolean(operation, to: ids)
            guard board.objects.count == 1, let result = board.objects.first,
                  resultID == lower.id, result.id == lower.id, result.vectorPath?.closed == true,
                  samples.map({ result.documentPath.contains($0, using: .winding) }) == expected else {
                throw CheckFailure("Unexpected editable result for \(operation.rawValue).")
            }
        }
    }

    private static func checkCompoundPath() throws {
        let group = CanvasObject(kind: .group, x: 0, y: 0, width: 1, height: 1)
        var lower = CanvasObject(kind: .rectangle, x: 20, y: 30, width: 80, height: 50)
        lower.parentID = group.id
        lower.rotation = 32
        lower.flippedHorizontally = true
        lower.color = .orange
        var cutter = CanvasObject(kind: .ellipse, x: 45, y: 45, width: 30, height: 20)
        cutter.parentID = group.id
        cutter.rotation = -15
        let hole = CGPoint(x: 60, y: 55)
        let rim = CGPoint(x: 34, y: 0).applying(lower.documentTransform)
        var document = try ProjectDocument(name: "Boolean hole")
        document.artboards[0].objects = [group, lower, cutter]

        let resultID = try document.artboards[0].applyBoolean(.subtract, to: [lower.id, cutter.id])
        guard resultID == lower.id, document.artboards[0].objects.count == 2,
              let result = document.artboards[0].objects.last,
              result.parentID == group.id, result.color == lower.color,
              let path = result.vectorPath, path.contours.count == 2,
              !result.documentPath.contains(hole, using: .winding),
              result.documentPath.contains(rim, using: .winding),
              PathHandles(object: result, path: path).moving(
                .init(index: path.nodes.count, kind: .anchor), by: CGPoint(x: 1, y: 0)
              ) != nil else {
            throw CheckFailure("The transformed subtraction did not preserve the group, hole or editable nodes.")
        }

        let bytes = try JSONEncoder().encode(document)
        let reopened = try ProjectDocument.decode(contents: bytes, version: ProjectDocument.currentSchema)
        guard reopened == document else {
            throw CheckFailure("The compound path changed when reopened.")
        }
    }

    private static func checkBoundaryCases() throws {
        let lower = CanvasObject(kind: .rectangle, x: 0, y: 0, width: 20, height: 20)
        var upper = CanvasObject(kind: .rectangle, x: 20, y: 0, width: 20, height: 20)
        let ids: Set<UUID> = [lower.id, upper.id]
        var board = try ProjectDocument(name: "Boolean edge cases").artboards[0]
        board.objects = [lower, upper]
        let result = try board.applyBoolean(.intersect, to: ids)
        guard result == nil, board.objects.isEmpty else {
            throw CheckFailure("A shared edge produced a filled intersection.")
        }

        upper.locked = true
        board.objects = [lower, upper]
        do {
            _ = try board.applyBoolean(.union, to: ids)
            throw CheckFailure("A locked operand was accepted.")
        } catch BooleanGeometryError.invalidSelection {
            guard board.objects == [lower, upper] else {
                throw CheckFailure("Rejecting a locked operand changed the document.")
            }
        }
    }

    private static func checkSelfIntersection() throws {
        let corners = [
            CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 20),
            CGPoint(x: 0, y: 20), CGPoint(x: 20, y: 0)
        ]
        let nodes = corners.map { PathNode(anchor: $0) }
        guard let crossed = VectorPath.object(nodes: nodes, closed: true) else {
            throw CheckFailure("Could not construct a self-intersecting contour.")
        }
        let cover = CanvasObject(kind: .rectangle, x: -5, y: -5, width: 30, height: 30)
        var board = try ProjectDocument(name: "Boolean self-intersection").artboards[0]
        board.objects = [crossed, cover]
        _ = try board.applyBoolean(.intersect, to: [crossed.id, cover.id])

        let samples = [CGPoint(x: 10, y: 3), CGPoint(x: 10, y: 17), CGPoint(x: 2, y: 10)]
        guard let result = board.objects.first,
              samples.map({ result.documentPath.contains($0, using: .winding) }) == [true, true, false] else {
            throw CheckFailure("The intersection changed the filled regions of a self-intersecting contour.")
        }
    }

    private struct CheckFailure: LocalizedError {
        let message: String

        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
