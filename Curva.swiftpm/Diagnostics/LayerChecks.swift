import Foundation
import ImageIO

enum LayerChecks {
    static func run() async -> ProbeResult {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CurvaLayers-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)

        do {
            let base = try await store.create(name: "Layers", size: ProjectSize(width: 120, height: 100))
            var document = base.document
            var board = document.artboards[0]
            let rectangle = CanvasObject(kind: .rectangle, x: 10, y: 10, width: 20, height: 20)
            var front = CanvasObject(kind: .ellipse, x: 70, y: 20, width: 30, height: 30)
            front.color = .orange
            let second = CanvasObject(kind: .rectangle, x: 40, y: 15, width: 15, height: 20)
            board.objects = [rectangle, second, front]
            guard board.groupLayers([rectangle.id]) == nil,
                  let firstGroup = board.groupLayers([rectangle.id, second.id]),
                  board.groupLayers([rectangle.id, front.id]) == nil,
                  let outerGroup = board.groupLayers([firstGroup, front.id]),
                  !board.moveLayer(outerGroup, to: .inside(firstGroup)) else {
                return ProbeResult("Canvas grouping", false, "Grouping or cycle rejection failed.")
            }
            guard verifyBatchDeletion(board, group: firstGroup, child: rectangle.id, other: front.id, remaining: outerGroup) else {
                return ProbeResult("Canvas grouping", false, "Batch deletion did not preserve locks or remove the selected subtree.")
            }
            let nested = LayerHierarchy(board.objects)
            guard nested.rows().map(\.id) == [outerGroup, firstGroup, rectangle.id, second.id, front.id],
                  nested.byID[front.id]?.x == front.x,
                  nested.byID[rectangle.id]?.width == rectangle.width,
                  nested.selectableAncestor(of: rectangle.id, in: nil) == outerGroup,
                  nested.selectableAncestor(of: rectangle.id, in: outerGroup) == firstGroup,
                  nested.selectableAncestor(of: rectangle.id, in: firstGroup) == rectangle.id,
                  let movable = board.movableObjects(for: outerGroup), movable.count == 3 else {
                return ProbeResult("Canvas grouping", false, "Reparenting changed stacking order or coordinates.")
            }
            var reordered = board
            guard reordered.moveLayer(second.id, to: .below(rectangle.id)),
                  LayerHierarchy(reordered.objects).directChildren(of: firstGroup).map(\.id) == [second.id, rectangle.id],
                  reordered.moveLayer(second.id, to: .above(rectangle.id)),
                  LayerHierarchy(reordered.objects).directChildren(of: firstGroup).map(\.id) == [rectangle.id, second.id],
                  reordered.moveLayer(second.id, to: .below(firstGroup)),
                  LayerHierarchy(reordered.objects).directChildren(of: outerGroup).map(\.id) == [second.id, firstGroup, front.id] else {
                return ProbeResult("Canvas grouping", false, "Dragging above or below a layer did not preserve the requested order.")
            }
            var expected = second
            expected.parentID = outerGroup
            guard LayerHierarchy(reordered.objects).byID[second.id] == expected else {
                return ProbeResult("Canvas grouping", false, "Changing a layer's parent also changed its geometry or style.")
            }
            let shifted = movable.map { object in
                var changed = object
                changed.x += 3
                changed.y += 2
                return changed
            }
            guard board.translateObjects(shifted, focused: outerGroup),
                  board.movableObjects(for: outerGroup) == shifted else {
                return ProbeResult("Canvas grouping", false, "Group displacement did not move every object equally.")
            }
            guard let index = board.objects.firstIndex(where: { $0.id == outerGroup }) else {
                return ProbeResult("Canvas grouping", false, "Root group missing.")
            }
            board.objects[index].locked = true
            board.objects[index].hidden = true
            guard LayerHierarchy(board.objects).rows().allSatisfy({ $0.locked && $0.hidden }),
                  !board.moveLayer(rectangle.id, to: .root),
                  board.movableObjects(for: outerGroup) == nil else {
                return ProbeResult("Canvas grouping", false, "The group lock or visibility did not propagate.")
            }

            var copy = board
            copy.objects[index].locked = false
            guard let duplicate = copy.duplicateLayer(outerGroup),
                  LayerHierarchy(copy.objects).descendants(of: duplicate).count == 4,
                  copy.ungroup(outerGroup),
                  LayerHierarchy(copy.objects).byID[firstGroup]?.hidden == true else {
                return ProbeResult("Canvas grouping", false, "Duplicating or ungrouping the subtree failed.")
            }

            document.artboards[0] = board
            let saved = try await store.save(document, over: base)
            let reopened = try await store.open(saved.id)
            let assets = await store.assetFolder(for: saved.id)
            let hidden = reopened.document.artboards[0]
            var visible = hidden
            visible.objects[index].hidden = false
            let restoredBoard = visible
            guard hidden == board else {
                return ProbeResult("Canvas grouping", false, "Saved groups did not reopen.")
            }
            let renderOK = try await Task.detached {
                let hiddenPixel = try pixelOnExport(hidden, assets: assets)
                let visiblePixel = try pixelOnExport(restoredBoard, assets: assets)
                return hiddenPixel[3] == 0 && visiblePixel[3] == 255 && visiblePixel[2] > 160
            }.value
            return ProbeResult(
                "Canvas grouping", renderOK,
                "Multiple selection, nested order, group displacement, inherited lock, ungroup, batch deletion and reopen passed. Export visibility: \(renderOK)."
            )
        } catch {
            return ProbeResult("Canvas grouping", false, error.localizedDescription)
        }
    }

    private static func verifyBatchDeletion(
        _ board: Artboard, group: UUID, child: UUID, other: UUID, remaining: UUID
    ) -> Bool {
        var trial = board
        guard let index = trial.objects.firstIndex(where: { $0.id == child }) else { return false }
        let targets: Set<UUID> = [group, child, other]
        trial.objects[index].locked = true
        let protected = trial
        guard trial.deleteLayers(targets) == nil, trial == protected else { return false }
        trial.objects[index].locked = false
        let expected = LayerHierarchy(trial.objects).descendants(of: group).union(targets)
        guard trial.deleteLayers(targets) == expected else { return false }
        return trial.objects.map(\.id) == [remaining]
    }

    private static func pixelOnExport(_ board: Artboard, assets: URL) throws -> [UInt8] {
        let url = try RasterIO.export(board, from: assets, options: RasterExportOptions(), name: "Layer Check")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw RasterError.invalidImage }
        return try RasterChecks.pixel(in: image, x: 15, y: 15)
    }
}
