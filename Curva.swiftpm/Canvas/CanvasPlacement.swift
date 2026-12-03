import CoreGraphics
import Foundation

struct CanvasSnap {
    static let artboardEdgeTolerance: CGFloat = 12

    private let source: CGRect
    private let grid: CGFloat?
    private let artboardSize: CGSize?
    private let xTargets: [CGFloat]
    private let yTargets: [CGFloat]

    struct Match {
        enum Target: Equatable { case other, artboardEdge, artboardCenter }
        let anchor: CGFloat
        let line: CGFloat
        var target = Target.other

        var isArtboardEdge: Bool { target == .artboardEdge }

        func offset(for delta: CGFloat) -> CGFloat { line - (anchor + delta) }
    }

    struct Result {
        let move: CGPoint
        let horizontal: Match?
        let vertical: Match?
        var x: CGFloat? { horizontal?.line }
        var y: CGFloat? { vertical?.line }
    }

    init(artboard: Artboard, moving: [CanvasObject], settings: ArtboardAids) {
        let width = CGFloat(artboard.width)
        let height = CGFloat(artboard.height)
        let rows = LayerHierarchy(artboard.objects).rows()
        let hidden = Set(rows.filter(\.hidden).map(\.id))
        source = Self.bounds(of: moving.filter { !$0.hidden && !hidden.contains($0.id) })
        grid = settings.snapToGrid ? CGFloat(settings.gridSpacing) : nil
        artboardSize = settings.snapToArtboard ? CGSize(width: width, height: height) : nil

        var x: [CGFloat] = []
        var y: [CGFloat] = []
        if settings.snapToGuides {
            for guide in settings.guides {
                if guide.axis == .vertical, guide.position <= Double(width) { x.append(CGFloat(guide.position)) }
                if guide.axis == .horizontal, guide.position <= Double(height) { y.append(CGFloat(guide.position)) }
            }
        }
        if settings.snapToObjects {
            let excluded = Set(moving.map(\.id))
            for row in rows
            where !row.hidden && row.object.kind != .group && !excluded.contains(row.id) {
                let bounds = row.object.documentPath.boundingBoxOfPath
                x += [bounds.minX, bounds.midX, bounds.maxX]
                y += [bounds.minY, bounds.midY, bounds.maxY]
            }
        }
        xTargets = x
        yTargets = y
    }

    func placement(for move: CGPoint, atScale scale: CGFloat, retaining previous: Result? = nil) -> Result {
        guard !source.isNull else { return Result(move: move, horizontal: nil, vertical: nil) }
        let x = axisMatch(anchors: [source.minX, source.midX, source.maxX], delta: move.x,
                          artboardLength: artboardSize?.width, targets: xTargets, scale: scale,
                          previous: previous?.horizontal)
        let y = axisMatch(anchors: [source.minY, source.midY, source.maxY], delta: move.y,
                          artboardLength: artboardSize?.height, targets: yTargets, scale: scale,
                          previous: previous?.vertical)
        return Result(move: CGPoint(x: move.x + (x?.offset(for: move.x) ?? 0),
                                    y: move.y + (y?.offset(for: move.y) ?? 0)),
                      horizontal: x, vertical: y)
    }

    static func resizeEdges(
        near point: CGPoint, on artboard: CGSize, atScale scale: CGFloat, retaining previous: Result?
    ) -> Result {
        let tolerance = artboardEdgeTolerance / scale
        func edge(near coordinate: CGFloat, length: CGFloat, previous: Match?) -> Match? {
            if let previous, previous.isArtboardEdge, abs(previous.line - coordinate) <= tolerance * 1.4 {
                return Match(anchor: coordinate, line: previous.line, target: .artboardEdge)
            }
            let boundary = abs(coordinate) <= abs(length - coordinate) ? 0 : length
            guard abs(boundary - coordinate) <= tolerance else { return nil }
            return Match(anchor: coordinate, line: boundary, target: .artboardEdge)
        }

        let x = edge(near: point.x, length: artboard.width, previous: previous?.horizontal)
        let y = edge(near: point.y, length: artboard.height, previous: previous?.vertical)
        let correction = CGPoint(x: x?.offset(for: 0) ?? 0, y: y?.offset(for: 0) ?? 0)
        return Result(move: correction, horizontal: x, vertical: y)
    }

    private func axisMatch(
        anchors: [CGFloat], delta: CGFloat, artboardLength: CGFloat?, targets: [CGFloat], scale: CGFloat,
        previous: Match?
    ) -> Match? {
        let tolerance = 8 / scale
        var center: Match?
        if let artboardLength {
            let edgeTolerance = Self.artboardEdgeTolerance / scale
            if let previous, previous.isArtboardEdge, abs(previous.offset(for: delta)) <= edgeTolerance * 1.4 {
                return previous
            }
            let edges = [Match(anchor: anchors[0], line: 0, target: .artboardEdge),
                         Match(anchor: anchors[2], line: artboardLength, target: .artboardEdge)]
            let edge = edges.min { abs($0.offset(for: delta)) < abs($1.offset(for: delta)) }
            if let edge, abs(edge.offset(for: delta)) <= edgeTolerance { return edge }
            let candidate = Match(anchor: anchors[1], line: artboardLength / 2, target: .artboardCenter)
            let allowance = previous?.target == .artboardCenter ? tolerance * 1.4 : tolerance
            if abs(candidate.offset(for: delta)) <= allowance { center = candidate }
        }

        let retained = previous?.target == .other ? previous : nil
        let other = bestMatch(anchors, delta: delta, targets: targets, tolerance: tolerance, previous: retained)
        if let center, other.map({ abs($0.offset(for: delta)) >= abs(center.offset(for: delta)) }) ?? true {
            return center
        }
        return other
    }

    private func bestMatch(
        _ anchors: [CGFloat], delta: CGFloat, targets: [CGFloat], tolerance: CGFloat, previous: Match?
    ) -> Match? {
        if let previous, abs(previous.offset(for: delta)) <= tolerance * 1.4 {
            return previous
        }
        var best: Match?
        var distance = tolerance
        for anchor in anchors {
            let position = anchor + delta
            for target in targets {
                let next = abs(target - position)
                if next <= distance {
                    distance = next
                    best = Match(anchor: anchor, line: target)
                }
            }
            if let grid {
                let line = (position / grid).rounded() * grid
                let next = abs(line - position)
                if next <= distance {
                    distance = next
                    best = Match(anchor: anchor, line: line)
                }
            }
        }
        return best
    }

    static func bounds(of objects: [CanvasObject]) -> CGRect {
        objects.reduce(CGRect.null) { $0.union($1.documentPath.boundingBoxOfPath) }
    }
}

enum CanvasAlignment: String, CaseIterable, Identifiable {
    case left = "Align Left"
    case centerX = "Center Horizontally"
    case right = "Align Right"
    case top = "Align Top"
    case centerY = "Center Vertically"
    case bottom = "Align Bottom"
    case distributeX = "Distribute Horizontally"
    case distributeY = "Distribute Vertically"

    var id: Self { self }
    var distributes: Bool { self == .distributeX || self == .distributeY }
}

enum AlignmentReference: String, CaseIterable, Identifiable {
    case selection = "Selection"
    case artboard = "Artboard"
    case key = "Key Object"

    var id: Self { self }
}

extension Artboard {
    mutating func align(
        _ ids: Set<UUID>, using action: CanvasAlignment,
        reference source: AlignmentReference = .selection, key: UUID? = nil
    ) -> Bool {
        let units = objects.filter { ids.contains($0.id) }.compactMap { object -> (UUID, [CanvasObject], CGRect)? in
            guard let movable = movableObjects(for: object.id), !movable.isEmpty else { return nil }
            let bounds = CanvasSnap.bounds(of: movable)
            return bounds.isNull ? nil : (object.id, movable, bounds)
        }
        guard !units.isEmpty, units.count == ids.count, !action.distributes || units.count >= 3 else { return false }
        let reference: CGRect
        if source == .artboard || units.count == 1 {
            reference = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        } else if source == .key {
            guard !action.distributes, let key, let target = units.first(where: { $0.0 == key }) else { return false }
            reference = target.2
        } else {
            reference = units.reduce(CGRect.null) { $0.union($1.2) }
        }
        let horizontal = action == .distributeX
        let sorted = action.distributes ? units.sorted {
            horizontal ? $0.2.minX < $1.2.minX : $0.2.minY < $1.2.minY
        } : units
        let totalSize = sorted.reduce(CGFloat.zero) { $0 + (horizontal ? $1.2.width : $1.2.height) }
        let spacing = action.distributes
            ? ((horizontal ? reference.width : reference.height) - totalSize) / CGFloat(sorted.count - 1)
            : 0
        var cursor = horizontal ? reference.minX : reference.minY
        var result = self

        for (id, members, bounds) in sorted {
            let delta: CGPoint
            switch action {
            case .left: delta = CGPoint(x: reference.minX - bounds.minX, y: 0)
            case .centerX: delta = CGPoint(x: reference.midX - bounds.midX, y: 0)
            case .right: delta = CGPoint(x: reference.maxX - bounds.maxX, y: 0)
            case .top: delta = CGPoint(x: 0, y: reference.minY - bounds.minY)
            case .centerY: delta = CGPoint(x: 0, y: reference.midY - bounds.midY)
            case .bottom: delta = CGPoint(x: 0, y: reference.maxY - bounds.maxY)
            case .distributeX:
                delta = CGPoint(x: cursor - bounds.minX, y: 0)
                cursor += bounds.width + spacing
            case .distributeY:
                delta = CGPoint(x: 0, y: cursor - bounds.minY)
                cursor += bounds.height + spacing
            }
            let changed = members.map { object in
                var moved = object
                moved.x += Double(delta.x)
                moved.y += Double(delta.y)
                return moved
            }
            guard result.translateObjects(changed, focused: id) else { return false }
        }
        guard self != result else { return false }
        self = result
        return true
    }
}
