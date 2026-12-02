import CoreGraphics
import Foundation

enum BooleanOperation: String, CaseIterable {
    case union = "Union"
    case subtract = "Subtract"
    case intersect = "Intersect"
    case xor = "XOR"

    func combine(_ lower: CGPath, _ upper: CGPath) -> CGPath {
        switch self {
        case .union: lower.union(upper, using: .winding)
        case .subtract: lower.subtracting(upper, using: .winding)
        case .intersect: lower.intersection(upper, using: .winding)
        case .xor: lower.symmetricDifference(upper, using: .winding)
        }
    }
}

enum BooleanGeometryError: LocalizedError {
    case invalidSelection
    case invalidResult

    var errorDescription: String? {
        switch self {
        case .invalidSelection: "Select two visible, unlocked closed shapes in the same group."
        case .invalidResult: "Curva could not create an editable contour from this result."
        }
    }
}

extension LayerHierarchy {
    func booleanOperands(for ids: Set<UUID>) -> (lower: CanvasObject, upper: CanvasObject)? {
        guard ids.count == 2, let first = ids.first, let parent = byID[first] else { return nil }
        let siblings = directChildren(of: parent.parentID).filter { ids.contains($0.id) }
        guard siblings.count == 2, siblings.allSatisfy({ object in
            !object.isOpenPath && object.kind != .image && object.kind != .text && object.kind != .group
        }) else { return nil }

        var ancestor: UUID? = parent.id
        while let id = ancestor, let object = byID[id] {
            guard !object.locked, !object.hidden else { return nil }
            ancestor = object.parentID
        }
        let other = siblings[0].id == first ? siblings[1] : siblings[0]
        guard !other.locked, !other.hidden else { return nil }
        return (siblings[0], siblings[1])
    }
}

extension Artboard {
    mutating func applyBoolean(_ operation: BooleanOperation, to ids: Set<UUID>) throws -> UUID? {
        guard let (lower, upper) = LayerHierarchy(objects).booleanOperands(for: ids) else {
            throw BooleanGeometryError.invalidSelection
        }

        // Compute in the lower layer's coordinates so its rotation and reflection can be retained.
        var inverse = lower.documentTransform.inverted()
        guard let cutter = upper.documentPath.copy(using: &inverse) else {
            throw BooleanGeometryError.invalidResult
        }
        let result = operation.combine(lower.localPath, cutter)
        let bounds = result.boundingBoxOfPath
        if result.isEmpty || bounds.isEmpty {
            objects.removeAll { ids.contains($0.id) }
            return nil
        }

        guard let contours = VectorPath.readContours(result), !contours.isEmpty,
              contours.allSatisfy(\.closed),
              let fitted = VectorPath.fit(contours: contours.map(\.nodes), closed: true) else {
            throw BooleanGeometryError.invalidResult
        }

        let center = CGPoint(x: fitted.frame.midX, y: fitted.frame.midY).applying(lower.documentTransform)
        var framed = lower
        framed.width = Double(fitted.frame.width)
        framed.height = Double(fitted.frame.height)
        framed.x = Double(center.x) - framed.width / 2
        framed.y = Double(center.y) - framed.height / 2
        guard let replacement = framed.replacingGeometry(with: fitted.path) else {
            throw BooleanGeometryError.invalidResult
        }

        objects = objects.compactMap { object in
            if object.id == lower.id { return replacement }
            return object.id == upper.id ? nil : object
        }
        return replacement.id
    }
}
