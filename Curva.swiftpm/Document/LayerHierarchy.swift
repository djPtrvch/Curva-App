import Foundation

struct LayerRow: Identifiable {
    var id: UUID { object.id }
    let object: CanvasObject
    let depth: Int
    let hidden: Bool
    let locked: Bool
}

struct LayerHierarchy {
    static let maximumDepth = 24

    let byID: [UUID: CanvasObject]
    private let children: [UUID?: [CanvasObject]]

    init(_ objects: [CanvasObject]) {
        byID = Dictionary(objects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        children = Dictionary(grouping: objects, by: \.parentID)
    }

    func directChildren(of parent: UUID?) -> [CanvasObject] {
        children[parent] ?? []
    }

    func rows(collapsed: Set<UUID> = [], frontToBack: Bool = false) -> [LayerRow] {
        var result: [LayerRow] = []

        func visit(_ parent: UUID?, depth: Int, hidden: Bool, locked: Bool) {
            guard depth <= Self.maximumDepth, let siblings = children[parent] else { return }
            for index in siblings.indices {
                let object = siblings[frontToBack ? siblings.count - 1 - index : index]
                let row = LayerRow(object: object, depth: depth,
                                   hidden: hidden || object.hidden, locked: locked || object.locked)
                result.append(row)
                if object.kind == .group && !collapsed.contains(object.id) {
                    visit(object.id, depth: depth + 1, hidden: row.hidden, locked: row.locked)
                }
            }
        }

        visit(nil, depth: 0, hidden: false, locked: false)
        return result
    }

    func isLocked(_ id: UUID?) -> Bool {
        var current = id
        var visited = Set<UUID>()
        while let id = current, visited.insert(id).inserted, let object = byID[id] {
            if object.locked { return true }
            current = object.parentID
        }
        return false
    }

    func selectableAncestor(of id: UUID, in scope: UUID?) -> UUID? {
        var candidate = id
        while let object = byID[candidate] {
            if object.parentID == scope { return candidate }
            guard let parent = object.parentID else { return nil }
            candidate = parent
        }
        return nil
    }

    func deletionSet(for ids: Set<UUID>) -> Set<UUID>? {
        guard !ids.isEmpty else { return nil }
        var removal = ids
        for id in ids {
            guard byID[id] != nil, !isLocked(id) else { return nil }
            removal.formUnion(descendants(of: id))
        }
        guard !removal.contains(where: { byID[$0]?.locked == true }) else { return nil }
        return removal
    }

    func descendants(of id: UUID) -> Set<UUID> {
        var items = (children[id] ?? []).map(\.id)
        var result = Set<UUID>()
        while let next = items.popLast(), result.insert(next).inserted {
            items.append(contentsOf: (children[next] ?? []).map(\.id))
        }
        return result
    }
}

enum LayerPlacement {
    case inside(UUID)
    case above(UUID)
    case below(UUID)
    case root
}

extension Artboard {
    mutating func moveLayer(_ id: UUID, to placement: LayerPlacement) -> Bool {
        let hierarchy = LayerHierarchy(objects)
        guard let source = hierarchy.byID[id], !hierarchy.isLocked(id) else { return false }

        let parent: UUID?
        let relativeTarget: (id: UUID, offset: Int)?
        switch placement {
        case .inside(let group):
            guard hierarchy.byID[group]?.kind == .group else { return false }
            parent = group
            relativeTarget = nil
        case .above(let sibling), .below(let sibling):
            guard sibling != id, let target = hierarchy.byID[sibling] else { return false }
            parent = target.parentID
            if case .above = placement {
                relativeTarget = (id: sibling, offset: 1)
            } else {
                relativeTarget = (id: sibling, offset: 0)
            }
        case .root:
            parent = nil
            relativeTarget = nil
        }

        guard parent != id, !hierarchy.isLocked(parent) else { return false }
        if let parent, hierarchy.descendants(of: id).contains(parent) { return false }
        var result = objects.filter { $0.id != id }
        var moved = source
        moved.parentID = parent
        if let relativeTarget, let sibling = result.firstIndex(where: { $0.id == relativeTarget.id }) {
            result.insert(moved, at: sibling + relativeTarget.offset)
        } else {
            result.append(moved)
        }

        let movedRows = LayerHierarchy(result).rows()
        guard movedRows.count == result.count,
              moved.parentID != source.parentID || movedRows.map(\.id) != hierarchy.rows().map(\.id) else {
            return false
        }
        objects = result
        return true
    }

    mutating func groupLayers(_ ids: Set<UUID>) -> UUID? {
        let hierarchy = LayerHierarchy(objects)
        let selected = objects.filter { ids.contains($0.id) }
        guard ids.count >= 2, selected.count == ids.count, let first = selected.first,
              selected.allSatisfy({ $0.parentID == first.parentID && !hierarchy.isLocked($0.id) }),
              let front = objects.lastIndex(where: { ids.contains($0.id) }) else { return nil }

        var group = CanvasObject(kind: .group, x: 0, y: 0, width: 1, height: 1)
        group.parentID = first.parentID
        var result = objects
        for index in result.indices where ids.contains(result[index].id) {
            result[index].parentID = group.id
        }
        result.insert(group, at: front)
        guard LayerHierarchy(result).rows().count == result.count else { return nil }
        objects = result
        return group.id
    }

    mutating func ungroup(_ id: UUID) -> Bool {
        let hierarchy = LayerHierarchy(objects)
        guard !hierarchy.isLocked(id),
              let index = objects.firstIndex(where: { $0.id == id && $0.kind == .group }) else { return false }
        let group = objects[index]
        var promoted = objects.filter { $0.parentID == id }
        for index in promoted.indices {
            promoted[index].parentID = group.parentID
            if group.hidden { promoted[index].hidden = true }
        }
        let insertion = objects[..<index].filter { $0.parentID != id }.count
        objects.removeAll { $0.id == id || $0.parentID == id }
        objects.insert(contentsOf: promoted, at: insertion)
        return true
    }

    mutating func duplicateLayer(_ id: UUID) -> UUID? {
        let hierarchy = LayerHierarchy(objects)
        guard !hierarchy.isLocked(id), let index = objects.firstIndex(where: { $0.id == id }) else { return nil }
        let descendants = hierarchy.descendants(of: id)
        let layers = [objects[index]] + objects.filter { descendants.contains($0.id) }
        let replacements = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, UUID()) })
        let copies = layers.compactMap { layer -> CanvasObject? in
            guard let id = replacements[layer.id] else { return nil }
            let parent = layer.parentID.flatMap { replacements[$0] } ?? layer.parentID
            return layer.copy(withID: id, parent: parent, offset: 36)
        }
        guard copies.count == layers.count, copies.allSatisfy(\.isValid) else { return nil }
        objects.insert(contentsOf: copies, at: index + 1)
        return copies.first?.id
    }

    mutating func deleteLayer(_ id: UUID) -> Bool {
        deleteLayers([id]) != nil
    }

    mutating func deleteLayers(_ ids: Set<UUID>) -> Set<UUID>? {
        guard let removal = LayerHierarchy(objects).deletionSet(for: ids) else { return nil }
        objects.removeAll { removal.contains($0.id) }
        return removal
    }

    func insertionParent(for selection: UUID?) -> UUID? {
        guard let selection, let layer = objects.first(where: { $0.id == selection }) else { return nil }
        return layer.kind == .group ? layer.id : layer.parentID
    }

    mutating func moveSibling(_ id: UUID, direction: Int) -> Bool {
        guard let index = objects.firstIndex(where: { $0.id == id }) else { return false }
        let parent = objects[index].parentID
        let siblings = objects.indices.filter { objects[$0].parentID == parent }
        guard let offset = siblings.firstIndex(of: index), siblings.indices.contains(offset + direction) else {
            return false
        }
        objects.swapAt(index, siblings[offset + direction])
        return true
    }
}

extension Artboard {
    func movableObjects(for id: UUID) -> [CanvasObject]? {
        let hierarchy = LayerHierarchy(objects)
        guard let selected = hierarchy.byID[id], !hierarchy.isLocked(id) else { return nil }
        if selected.kind != .group { return [selected] }
        let descendants = hierarchy.descendants(of: id)
        let children = objects.filter { descendants.contains($0.id) }
        guard !children.contains(where: \.locked) else { return nil }
        return children.filter { $0.kind != .group }
    }

    mutating func applyWarp(from original: CanvasObject, to replacement: CanvasObject) -> Bool {
        guard original.id == replacement.id, original.parentID == replacement.parentID,
              replacement.kind == .path, replacement.isValid, replacement != original,
              let index = objects.firstIndex(of: original),
              let row = LayerHierarchy(objects).rows().first(where: { $0.id == original.id }),
              !row.hidden, !row.locked else { return false }
        objects[index] = replacement
        return true
    }

    mutating func applyShapeTransform(_ changed: CanvasObject) -> Bool {
        guard let index = objects.firstIndex(where: { $0.id == changed.id }),
              objects[index].kind == changed.kind, changed.kind != .group,
              let row = LayerHierarchy(objects).rows().first(where: { $0.id == changed.id }),
              !row.hidden, !row.locked else { return false }
        var original = objects[index]
        original.x = changed.x
        original.y = changed.y
        original.width = changed.width
        original.height = changed.height
        original.rotation = changed.rotation
        original.cornerRadii = changed.cornerRadii
        original.uniformCornerRadius = changed.uniformCornerRadius
        original.polygon = changed.polygon
        original.vectorPath = changed.vectorPath
        guard original.isValid, original != objects[index] else { return false }
        objects[index] = original
        return true
    }

    mutating func translateObjects(_ changed: [CanvasObject], focused id: UUID) -> Bool {
        guard let original = movableObjects(for: id), !changed.isEmpty,
              original.map(\.id) == changed.map(\.id), changed.allSatisfy(\.isValid) else { return false }
        let points = Dictionary(uniqueKeysWithValues: changed.map { ($0.id, ($0.x, $0.y)) })
        for index in objects.indices {
            if let point = points[objects[index].id] {
                objects[index].x = point.0
                objects[index].y = point.1
            }
        }
        return true
    }
}
