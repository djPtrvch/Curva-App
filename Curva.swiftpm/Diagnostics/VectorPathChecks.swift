import CoreGraphics
import Foundation

enum VectorPathChecks {
    static func run() -> ProbeResult {
        let start = PathNode(anchor: CGPoint(x: 20, y: 120), tangent: CGPoint(x: 0, y: -80))
        let end = PathNode(anchor: CGPoint(x: 140, y: 120), tangent: CGPoint(x: 0, y: 80))
        let bottom = PathNode(anchor: CGPoint(x: 80, y: 180))
        guard let open = VectorPath.object(nodes: [start, end], closed: false),
              let closed = VectorPath.object(nodes: [start, end, bottom], closed: true),
              let path = open.vectorPath else {
            return ProbeResult("Vector paths", false, "Could not create open and closed paths.")
        }

        let pointOnCurve = CGPoint(x: 80, y: 60)
        let pointInside = CGPoint(x: 80, y: 120)
        let curve = open.contains(pointOnCurve, lineTolerance: 4)
            && !open.contains(pointInside, lineTolerance: 4)
            && closed.contains(pointInside, lineTolerance: 4)
        let handles = PathHandles(object: open, path: path)
        let target = PathHandles.Target(index: 0, kind: .anchor)
        let moved = handles.moving(target, by: CGPoint(x: 10, y: 0))

        do {
            var document = try ProjectDocument(name: "Vector path diagnostics")
            document.artboards[0].objects = [open, closed]
            let edited = moved.map { document.artboards[0].applyShapeTransform($0) } ?? false
            let data = try JSONEncoder().encode(document)
            let restored = try ProjectDocument.decode(contents: data, version: ProjectDocument.currentSchema)
            let roundTrip = restored == document && restored.artboards[0].objects.first == moved
            let migrated = try ProjectDocument.decode(contents: dataWithoutPaths(), version: 13)
            let migration = migrated.schemaVersion == ProjectDocument.currentSchema
                && migrated.artboards[0].objects.first?.kind == .rectangle
            return ProbeResult("Vector paths", curve && edited && roundTrip && migration,
                               "Cubic and fill: \(curve). Node edit: \(edited). Reopened: \(roundTrip). v13: \(migration).")
        } catch {
            return ProbeResult("Vector paths", false, error.localizedDescription)
        }
    }

    private static func dataWithoutPaths() throws -> Data {
        var document = try ProjectDocument(name: "Legacy vector diagnostics")
        document.artboards[0].objects = [
            CanvasObject(kind: .rectangle, x: 10, y: 10, width: 20, height: 30)
        ]
        let data = try JSONEncoder().encode(document)
        var legacy = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        legacy["schemaVersion"] = 13
        return try JSONSerialization.data(withJSONObject: legacy)
    }
}

extension VectorPathChecks {
    static func editing() -> ProbeResult {
        let start = PathNode(anchor: CGPoint(x: 20, y: 120), tangent: CGPoint(x: 0, y: -80))
        let end = PathNode(anchor: CGPoint(x: 140, y: 120), tangent: CGPoint(x: 0, y: 80))
        var draft = PenDraft()
        draft.append(start)
        draft.append(end)
        draft.undo()
        let undo = draft.nodes == [start] && draft.redoNodes == [end]
        draft.redo()
        let history = undo && draft.nodes == [start, end] && draft.redoNodes.isEmpty

        guard let object = VectorPath.object(nodes: draft.nodes, closed: false), let path = object.vectorPath,
              let inserted = PathHandles(object: object, path: path).inserting(at: CGPoint(x: 80, y: 60), scale: 1),
              let split = inserted.vectorPath else {
            return ProbeResult("Path editing", false, "Could not split a cubic segment.")
        }
        let anchor = VectorPath.position(split.nodes[1].anchor.cgPoint, in: inserted.localFrame)
            .applying(inserted.documentTransform)
        let splitMatches = split.nodes.count == 3 && hypot(anchor.x - 80, anchor.y - 60) < 0.1
            && inserted.documentPath.currentPoint == object.documentPath.currentPoint
            && inserted.width == object.width && inserted.height == object.height
        let handles = PathHandles(object: inserted, path: split)
        let deletion = handles.deleting(index: 1)?.vectorPath?.nodes.count == 2
        let corner = handles.settingSmooth(false, index: 1)
        let changedType: Bool
        if let corner, let path = corner.vectorPath {
            let node = path.nodes[1]
            let smooth = PathHandles(object: corner, path: path).settingSmooth(true, index: 1)
            changedType = node.incoming == nil && node.outgoing == nil
                && smooth?.vectorPath?.nodes[1].smooth == true
        } else {
            changedType = false
        }

        let ellipse = CanvasObject(kind: .ellipse, x: 10, y: 20, width: 120, height: 80)
        let converted = ellipse.convertedToPath()
        let actual = converted?.documentPath.boundingBoxOfPath ?? .null
        let expected = ellipse.documentPath.boundingBoxOfPath
        let conversion = converted?.id == ellipse.id && converted?.vectorPath?.closed == true
            && abs(actual.minX - expected.minX) < 0.001 && abs(actual.minY - expected.minY) < 0.001
            && abs(actual.maxX - expected.maxX) < 0.001 && abs(actual.maxY - expected.maxY) < 0.001
        return ProbeResult("Path editing", history && splitMatches && deletion && changedType && conversion,
                           "Draft history: \(history). Split: \(splitMatches). Delete: \(deletion). Point type: \(changedType). Convert: \(conversion).")
    }
}

extension VectorPathChecks {
    static func pencil() -> ProbeResult {
        var line = PencilStroke()
        for x in 0...40 { line.record(CGPoint(x: CGFloat(x), y: 40), scale: 1) }
        line.record(CGPoint(x: 41, y: 40), scale: 1, final: true)
        let lineObject = line.object(at: 1)
        let straight = lineObject?.vectorPath?.nodes.count == 2
            && lineObject?.documentPath.currentPoint == CGPoint(x: 41, y: 40)
            && lineObject?.style?.stroke.width == 3

        var arc = PencilStroke()
        for step in 0...24 {
            let angle = CGFloat(step) * .pi / 24
            let point = CGPoint(x: 100 + cos(angle) * 60, y: 100 + sin(angle) * 60)
            arc.record(point, scale: 1, final: step == 24)
        }
        let arcPath = arc.object(at: 1)?.vectorPath
        let smoothNodes = arcPath?.nodes.contains(where: { $0.smooth == true }) ?? false
        let smooth = arcPath?.closed == false && smoothNodes
        let simplified = (arcPath?.nodes.count ?? Int.max) < arc.points.count

        var corner = PencilStroke()
        for point in [CGPoint(x: 0, y: 60), CGPoint(x: 60, y: 60), CGPoint(x: 60, y: 0)] {
            corner.record(point, scale: 1)
        }
        let cornerNodes = corner.object(at: 1)?.vectorPath?.nodes
        let sharp = cornerNodes?.count == 3 && cornerNodes?[1].smooth != true
        return ProbeResult("Pencil paths", straight && smooth && simplified && sharp,
                           "Line and final sample: \(straight). Cubics: \(smooth). Simplified: \(simplified). Corner: \(sharp).")
    }
}

extension VectorPathChecks {
    static func brush() -> ProbeResult {
        var line = PencilStroke()
        line.record(CGPoint(x: 25, y: 40), scale: 1)
        line.record(CGPoint(x: 90, y: 40), scale: 1, final: true)
        let ink = RGBA(red: 0, green: 0, blue: 1, alpha: 1)
        let stroke = ShapeStroke(color: .blue, width: 30, cap: .square, join: .bevel, customColor: ink)
        guard let object = line.object(at: 1, stroke: stroke) else {
            return ProbeResult("Vector brush", false, "Could not create a brush stroke.")
        }

        do {
            var document = try ProjectDocument(name: "Vector brush diagnostics", size: .init(width: 120, height: 80))
            document.artboards[0].objects = [object]
            let data = try JSONEncoder().encode(document)
            let restored = try ProjectDocument.decode(contents: data, version: ProjectDocument.currentSchema)
            var board = restored.artboards[0]
            board.background = .white
            let point = CGPoint(x: 55, y: 52)
            let capPoint = CGPoint(x: 13, y: 52)
            let thick = SceneRenderer.sample(board, at: point, images: [:]) == ink
            let squareCap = SceneRenderer.sample(board, at: capPoint, images: [:]) == ink
            let saved = board.objects.first?.style?.stroke == stroke
                && board.objects.first?.vectorPath == object.vectorPath
            board.objects[0].style?.stroke.width = 8
            let thin = SceneRenderer.sample(board, at: point, images: [:]) == ObjectColor.white.rgba
            return ProbeResult("Vector brush", saved && thick && squareCap && thin,
                               "Saved stroke and path: \(saved). Thick stroke: \(thick). Square cap: \(squareCap). Width edit: \(thin).")
        } catch {
            return ProbeResult("Vector brush", false, error.localizedDescription)
        }
    }
}

extension VectorPathChecks {
    static func decoratedStrokes() -> ProbeResult {
        let start = PathNode(anchor: CGPoint(x: 30, y: 50))
        let end = PathNode(anchor: CGPoint(x: 170, y: 50))
        guard var object = VectorPath.object(nodes: [start, end], closed: false) else {
            return ProbeResult("Stroke profiles and markers", false, "Could not create the source path.")
        }
        let ink = RGBA(red: 0, green: 0, blue: 1, alpha: 1)
        let background = ObjectColor.white.rgba
        let middle = CGPoint(x: 100, y: 58)
        let nearTip = CGPoint(x: 33, y: 58)
        var style = LayerStyle.fallback(for: object)
        style.stroke = ShapeStroke(color: .blue, width: 20, cap: .butt, customColor: ink, profile: .tapered)
        object.style = style
        var board = Artboard(id: UUID(), width: 220, height: 110, objects: [object], background: .white)
        let tapered = SceneRenderer.sample(board, at: middle, images: [:]) == ink
            && SceneRenderer.sample(board, at: nearTip, images: [:]) == background

        style.stroke.profile = .uniform
        board.objects[0].style = style
        let uniform = SceneRenderer.sample(board, at: nearTip, images: [:]) == ink

        style.stroke = ShapeStroke(color: .blue, width: 10, cap: .butt, customColor: ink,
                                  startMarker: .ring, endMarker: .sharpArrow, profile: .tapered)
        object.style = style
        board.objects[0] = object
        let ring = SceneRenderer.sample(board, at: CGPoint(x: 30, y: 50), images: [:]) == background
            && SceneRenderer.sample(board, at: CGPoint(x: 30, y: 65), images: [:]) == ink
        let arrow = SceneRenderer.sample(board, at: CGPoint(x: 148, y: 57), images: [:]) == ink
            && object.contains(CGPoint(x: 148, y: 57), lineTolerance: 1)
        let bounds = object.decoratedPathBounds.minX < 20 && object.decoratedPathBounds.maxX > 170
        do {
            var document = try ProjectDocument(name: "Stroke marker diagnostics")
            document.artboards = [board]
            let data = try JSONEncoder().encode(document)
            let restored = try ProjectDocument.decode(contents: data, version: ProjectDocument.currentSchema)
            let saved = restored.artboards[0].objects.first?.style?.stroke == style.stroke

            style.stroke.startMarker = nil
            style.stroke.endMarker = nil
            style.stroke.profile = nil
            document.artboards[0].objects[0].style = style
            let previous = try JSONEncoder().encode(document)
            var legacy = try JSONSerialization.jsonObject(with: previous) as? [String: Any] ?? [:]
            legacy["schemaVersion"] = 14
            let legacyData = try JSONSerialization.data(withJSONObject: legacy)
            let migrated = try ProjectDocument.decode(contents: legacyData, version: 14)
            let old = migrated.schemaVersion == ProjectDocument.currentSchema
                && migrated.artboards[0].objects.first?.style?.stroke.hasMarkers == false
            return ProbeResult("Stroke profiles and markers", tapered && uniform && ring && arrow && bounds && saved && old,
                               "Tapered: \(tapered). Uniform: \(uniform). Ring: \(ring). Arrow: \(arrow). Bounds: \(bounds). Saved: \(saved). v14: \(old).")
        } catch {
            return ProbeResult("Stroke profiles and markers", false, error.localizedDescription)
        }
    }
}

extension VectorPathChecks {
    static func brushProfilesAndCaps() -> ProbeResult {
        let start = PathNode(anchor: CGPoint(x: 35, y: 70))
        let end = PathNode(anchor: CGPoint(x: 165, y: 70))
        guard var object = VectorPath.object(nodes: [start, end], closed: false) else {
            return ProbeResult("Brush profiles and ends", false, "Could not create the source path.")
        }
        let color = RGBA(red: 0, green: 0, blue: 1, alpha: 1)
        let white = ObjectColor.white.rgba
        var style = LayerStyle.fallback(for: object)
        style.stroke = ShapeStroke(color: .blue, width: 30, customColor: color,
                                  startMarker: .butt, endMarker: .square, profile: .uniform)
        object.style = style
        var board = Artboard(id: UUID(), width: 220, height: 145, objects: [object], background: .white)
        let caps = style.stroke.termination(atStart: true) == .butt
            && style.stroke.termination(atStart: false) == .square
            && SceneRenderer.sample(board, at: CGPoint(x: 26, y: 70), images: [:]) == white
            && SceneRenderer.sample(board, at: CGPoint(x: 174, y: 80), images: [:]) == color
        style.stroke.profile = .wedge
        board.objects[0].style = style
        let wedge = SceneRenderer.sample(board, at: CGPoint(x: 42, y: 79), images: [:]) == white
            && SceneRenderer.sample(board, at: CGPoint(x: 155, y: 79), images: [:]) == color

        let brushLine = CGMutablePath()
        brushLine.move(to: CGPoint(x: 30, y: 70))
        brushLine.addLine(to: CGPoint(x: 140, y: 70))
        let upright = CGMutablePath()
        upright.move(to: CGPoint(x: 70, y: 10))
        upright.addLine(to: CGPoint(x: 70, y: 120))
        let nib = ShapeStroke(width: 30, profile: .calligraphy)
        let across = ProfiledStroke.outline(for: brushLine, stroke: nib)?.boundingBoxOfPath.height ?? 0
        let up = ProfiledStroke.outline(for: upright, stroke: nib)?.boundingBoxOfPath.width ?? 0
        let calligraphy = across > 0 && up > across + 5
        let choices = BrushProfile.allCases.count == 4

        style.stroke.startMarker = .ring
        style.stroke.endMarker = .draftingArrow
        object.style = style
        let baseline = object.strokeMarkers(for: style.stroke)
        style.stroke.startMarkerScale = 1.5
        style.stroke.endMarkerScale = 0.5
        let resized = object.strokeMarkers(for: style.stroke)
        let sizes: Bool
        if baseline.count == 2, resized.count == 2 {
            let startSize = resized[0].ink.boundingBoxOfPath.height / baseline[0].ink.boundingBoxOfPath.height
            let endSize = resized[1].ink.boundingBoxOfPath.width / baseline[1].ink.boundingBoxOfPath.width
            sizes = abs(startSize - 1.5) < 0.01 && abs(endSize - 0.5) < 0.01
        } else {
            sizes = false
        }
        let passed = caps && wedge && calligraphy && choices && sizes
        return ProbeResult("Brush profiles and ends", passed,
                           "Independent caps: \(caps). Wedge: \(wedge). Directional nib: \(calligraphy). Four profiles: \(choices). Marker sizes: \(sizes).")
    }
}

extension VectorPathChecks {
    static func eraser() -> ProbeResult {
        let rectangle = CanvasObject(kind: .rectangle, x: 30, y: 30, width: 100, height: 100)
        var locked = CanvasObject(kind: .rectangle, x: 60, y: 60, width: 40, height: 40)
        locked.locked = true
        let first = PathNode(anchor: CGPoint(x: 20, y: 170))
        let last = PathNode(anchor: CGPoint(x: 160, y: 170))
        guard var line = VectorPath.object(nodes: [first, last], closed: false) else {
            return ProbeResult("Vector eraser", false, "Could not create an open path.")
        }
        var style = LayerStyle.fallback(for: line)
        style.stroke.startMarker = .dot
        style.stroke.endMarker = .draftingArrow
        line.style = style
        var board = Artboard(id: UUID(), width: 200, height: 220, objects: [rectangle, locked, line])

        let center = CGPoint(x: 80, y: 80)
        let dot = VectorEraser(centerline: CGMutablePath(), firstPoint: center, diameter: 30)
        let erased = dot.apply(to: &board, scope: nil)
        let cut = board.objects.first ?? rectangle
        let hole = erased && cut.id == rectangle.id && cut.vectorPath?.contours.count == 2
            && !cut.documentPath.contains(center) && cut.documentPath.contains(CGPoint(x: 40, y: 40))
        let protection = board.objects.contains(locked)

        let gesture = CGMutablePath()
        gesture.move(to: CGPoint(x: 80, y: 148))
        gesture.addLine(to: CGPoint(x: 80, y: 195))
        let sweep = VectorEraser(centerline: gesture, firstPoint: CGPoint(x: 80, y: 148), diameter: 20)
        let split = sweep.apply(to: &board, scope: nil)
        let pieces = board.objects.filter(\.isOpenPath)
        let editable = split && pieces.count == 2 && pieces.contains(where: { $0.id == line.id })
            && !pieces.contains(where: { $0.contains(CGPoint(x: 80, y: 170), lineTolerance: 1) })
        let marks = pieces.flatMap { object in
            [object.style?.stroke.startMarker, object.style?.stroke.endMarker].compactMap { $0 }
        }
        let ends = marks.contains(.dot) && marks.contains(.draftingArrow) && marks.filter { $0 == .butt }.count == 2

        do {
            var document = try ProjectDocument(name: "Vector eraser diagnostics")
            document.artboards = [board]
            try document.validate()
            let data = try JSONEncoder().encode(document)
            let restored = try ProjectDocument.decode(contents: data, version: ProjectDocument.currentSchema)
            let persisted = restored == document
            let passed = hole && protection && editable && ends && persisted
            return ProbeResult("Vector eraser", passed,
                               "Compound hole: \(hole). Locked layer: \(protection). Editable split: \(editable). Ends: \(ends). Reopened: \(persisted).")
        } catch {
            return ProbeResult("Vector eraser", false, error.localizedDescription)
        }
    }
}
