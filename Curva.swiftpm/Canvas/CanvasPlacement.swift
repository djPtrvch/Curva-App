import CoreGraphics
import Foundation

struct CanvasSnap {
    private let source: CGRect
    private let grid: CGFloat?
    private let xTargets: [CGFloat]
    private let yTargets: [CGFloat]

    struct Match {
        let anchor: CGFloat
        let line: CGFloat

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
        source = Self.bounds(of: moving)
        grid = settings.snapToGrid ? CGFloat(settings.gridSpacing) : nil

        var x: [CGFloat] = settings.snapToArtboard ? [0, width / 2, width] : []
        var y: [CGFloat] = settings.snapToArtboard ? [0, height / 2, height] : []
        if settings.snapToGuides {
            for guide in settings.guides {
                if guide.axis == .vertical, guide.position <= Double(width) { x.append(CGFloat(guide.position)) }
                if guide.axis == .horizontal, guide.position <= Double(height) { y.append(CGFloat(guide.position)) }
            }
        }
        if settings.snapToObjects {
            let excluded = Set(moving.map(\.id))
            for row in LayerHierarchy(artboard.objects).rows()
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
        let tolerance = 8 / scale
        let x = bestMatch([source.minX, source.midX, source.maxX],
                          delta: move.x, targets: xTargets, tolerance: tolerance, previous: previous?.horizontal)
        let y = bestMatch([source.minY, source.midY, source.maxY],
                          delta: move.y, targets: yTargets, tolerance: tolerance, previous: previous?.vertical)
        return Result(move: CGPoint(x: move.x + (x?.offset(for: move.x) ?? 0),
                                    y: move.y + (y?.offset(for: move.y) ?? 0)),
                      horizontal: x, vertical: y)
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
