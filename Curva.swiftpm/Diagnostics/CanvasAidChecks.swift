import CoreGraphics
import Foundation
import ImageIO

enum CanvasAidChecks {
    static func run() async -> ProbeResult {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CurvaGuides-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        do {
            let project = try await store.create(name: "Canvas Aids", size: ProjectSize(width: 200, height: 120))
            var document = project.document
            var board = document.artboards[0]
            let first = CanvasObject(kind: .rectangle, x: 10, y: 10, width: 20, height: 20)
            let middle = CanvasObject(kind: .ellipse, x: 60, y: 30, width: 20, height: 20)
            let last = CanvasObject(kind: .rectangle, x: 90, y: 20, width: 30, height: 20)
            board.objects = [first, middle, last]
            let prefs = ArtboardAids(
                showGrid: true, showRulers: true, gridSpacing: 20, snapToGuides: true,
                guides: [ArtboardGuide(axis: .vertical, position: 60), ArtboardGuide(axis: .horizontal, position: 80)],
                snapGuidesToRuler: true, snapGuidesToGrid: false
            )
            board.aids = prefs
            let snap = CanvasSnap(artboard: board, moving: [first], settings: prefs)
            let raw = CGPoint(x: 27, y: 0)
            let near = snap.placement(for: raw, atScale: 2)
            let far = snap.placement(for: raw, atScale: 4)
            let held = snap.placement(for: CGPoint(x: 25, y: 0), atScale: 2, retaining: near)
            let released = snap.placement(for: CGPoint(x: 24, y: 0), atScale: 2, retaining: held)
            let placed = near.move.x == 30 && near.x == 60 && far.move == raw && far.x == nil
                && held.move.x == 30 && held.x == 60 && released.move.x == 24 && released.x == nil
            let ids: Set<UUID> = [first.id, middle.id, last.id]
            let aligned = board.align(ids, using: .top)
                && board.objects.allSatisfy { $0.y == 10 }
                && board.align(ids, using: .distributeX)
                && board.objects.map(\.x) == [10, 50, 90]
            var single = board
            let centered = single.align([first.id], using: .centerX) && single.objects.first?.x == 90
            var keyed = board
            let keyAligned = keyed.align(ids, using: .left, reference: .key, key: middle.id)
                && keyed.objects.allSatisfy { $0.x == 50 }

            document.artboards[0] = board
            let saved = try await store.save(document, over: project)
            let reopened = try await store.open(saved.id)
            let persisted = reopened.document.artboards == [board]
            var rulersOff = prefs
            rulersOff.showRulers = false
            let rulerData = try JSONEncoder().encode(rulersOff)
            let restoredRulerSettings = try JSONDecoder().decode(ArtboardAids.self, from: rulerData)
            let rulerDefaults = ArtboardAids().rulersVisible && !restoredRulerSettings.rulersVisible
            let snapshot = reopened.document.artboards[0]
            let assets = await store.assetFolder(for: saved.id)
            let overlayExcluded = try await Task.detached {
                try exportExcludesAid(snapshot, assets: assets)
            }.value
            let gestures = await checksGuideHandles()
            let artboardSnap = checksArtboardSnap()
            return ProbeResult(
                "Guides, snap and alignment",
                placed && aligned && centered && keyAligned && persisted && overlayExcluded && gestures && rulerDefaults && artboardSnap,
                "Snap tolerance: \(placed). Align and distribute: \(aligned && centered && keyAligned). Reopened: \(persisted). Clean export: \(overlayExcluded). Guide handles and ruler position: \(gestures). Ruler defaults and opt-out: \(rulerDefaults). Artboard edges and center: \(artboardSnap)."
            )
        } catch {
            return ProbeResult("Guides, snap and alignment", false, error.localizedDescription)
        }
    }

    private static func checksArtboardSnap() -> Bool {
        let moving = CanvasObject(kind: .rectangle, x: 30, y: 25, width: 40, height: 20)
        let board = Artboard(id: UUID(), width: 200, height: 120, objects: [moving])
        let settings = ArtboardAids(snapToArtboard: true)
        let snap = CanvasSnap(artboard: board, moving: [moving], settings: settings)
        let leading = snap.placement(for: CGPoint(x: -25, y: -20), atScale: 2)
        let trailing = snap.placement(for: CGPoint(x: 125, y: 70), atScale: 2)
        let centered = snap.placement(for: CGPoint(x: 48, y: 23), atScale: 2)
        let pastEdge = snap.placement(for: CGPoint(x: -50, y: -35), atScale: 2, retaining: leading)
        let disabled = CanvasSnap(artboard: board, moving: [moving], settings: ArtboardAids())
            .placement(for: CGPoint(x: -25, y: -20), atScale: 2)
        return leading.move == CGPoint(x: -30, y: -25)
            && leading.horizontal?.isArtboardEdge == true && leading.vertical?.isArtboardEdge == true
            && trailing.move == CGPoint(x: 130, y: 75)
            && trailing.horizontal?.isArtboardEdge == true && trailing.vertical?.isArtboardEdge == true
            && centered.move == CGPoint(x: 50, y: 25)
            && pastEdge.x == nil && pastEdge.y == nil
            && disabled.x == nil && disabled.y == nil && disabled.move == CGPoint(x: -25, y: -20)
    }

    @MainActor
    private static func checksGuideHandles() -> Bool {
        let guide = ArtboardGuide(axis: .vertical, position: 60)
        let viewport = CanvasViewport(scale: 1, origin: CGPoint(x: 100, y: 50))
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let page = CGSize(width: 200, height: 120)
        let pageFrame = viewport.viewRect(for: CGRect(origin: .zero, size: page))
        let rulers = CanvasRulers.bands(around: pageFrame)
        guard rulers.top.minX == pageFrame.minX, rulers.top.maxY == pageFrame.minY,
              rulers.left.maxX == pageFrame.minX, rulers.left.minY == pageFrame.minY,
              rulers.corner.maxX == pageFrame.minX, rulers.corner.maxY == pageFrame.minY else { return false }

        var aids = ArtboardAids(gridSpacing: 25, guides: [guide], snapGuidesToGrid: true)
        let grid = CanvasGuideHandles(aids: aids, viewport: viewport, bounds: bounds, pageSize: page)
        guard case .add(.vertical)? = grid.target(at: CGPoint(x: 205, y: 50)),
              case .add(.horizontal)? = grid.target(at: CGPoint(x: 100, y: 92)),
              case .remove(let id)? = grid.target(at: CGPoint(x: 160, y: 110)),
              id == guide.id, grid.marker(at: CGPoint(x: 160, y: 40))?.id == guide.id else {
            return false
        }
        let moved = grid.moved(guide, by: CGPoint(x: 14, y: 15))
        guard moved.position == 75, moved.id == guide.id else { return false }

        aids.snapGuidesToGrid = false
        aids.snapGuidesToRuler = true
        let ruler = CanvasGuideHandles(aids: aids, viewport: viewport, bounds: bounds, pageSize: page)
        let snapped = ruler.moved(guide, by: CGPoint(x: 17, y: 0))
        return snapped.position == 80 && snapped.id == guide.id
    }

    private static func exportExcludesAid(_ board: Artboard, assets: URL) throws -> Bool {
        let url = try RasterIO.export(board, from: assets, options: RasterExportOptions(), name: "Guides")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw RasterError.invalidImage }
        let blank = try RasterChecks.pixel(in: image, x: 60, y: 80)
        let filled = try RasterChecks.pixel(in: image, x: 15, y: 15)
        return blank[3] == 0 && filled[3] == 255
    }
}
