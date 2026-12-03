import CoreGraphics
import Foundation

enum ShapeHandleChecks {
    static func run() -> ProbeResult {
        var rotated = CanvasObject(kind: .rectangle, x: 40, y: 50, width: 100, height: 80)
        rotated.rotation = 37
        rotated.flippedHorizontally = true
        let viewport = CanvasViewport(scale: 0.75, origin: CGPoint(x: 8, y: 12))
        let handles = ShapeHandles(object: rotated, viewport: viewport)
        let active = ShapeHandle.resize(.end, .end)
        let opposite = ShapeHandle.resize(.start, .start)
        let delta = CGPoint(x: -21, y: 18)
        let resized = handles.editing(active, by: delta)
        let resizedHandles = ShapeHandles(object: resized, viewport: viewport)
        let anchored = near(handles.position(of: opposite), resizedHandles.position(of: opposite))
        let grip = handles.position(of: active)
        let expected = CGPoint(x: grip.x + delta.x, y: grip.y + delta.y)
        let follows = near(expected, resizedHandles.position(of: active))

        let rectangle = CanvasObject(kind: .rectangle, x: 0, y: 0, width: 100, height: 80)
        let plain = ShapeHandles(object: rectangle, viewport: CanvasViewport())
        let rounded = plain.editing(.round(.topLeft), by: CGPoint(x: 32, y: 32))
        let nearTopLeft = rounded.documentPath.contains(CGPoint(x: 3, y: 3))
        let nearTopRight = rounded.documentPath.contains(CGPoint(x: 97, y: 3))
        let separateCorners = !nearTopLeft && nearTopRight && rounded.cornerRadii?[.topLeft] == 32
        let turned = plain.editing(.rotate, by: CGPoint(x: 70, y: 70))
        let rotate = abs(turned.rotation - 90) < 0.01 && rectangle.x == turned.x && rectangle.y == turned.y
        let reloaded = reloads(rounded)
        let hitTargets = checksHitTargets(plain)
        let cornerGeometry = checksCornerGeometry()
        let polygonHandles = checksPolygonHandles()
        let square = handles.editing(active, by: delta, constrainSize: true)
        let squareHandles = ShapeHandles(object: square, viewport: viewport)
        let ellipse = CanvasObject(kind: .ellipse, x: 10, y: 20, width: 90, height: 50)
        let ovalHandles = ShapeHandles(object: ellipse, viewport: CanvasViewport())
        let circle = ovalHandles.editing(.resize(.end, .middle), by: CGPoint(x: -10, y: 0), constrainSize: true)
        let circleHandles = ShapeHandles(object: circle, viewport: CanvasViewport())
        let leftEdge = ShapeHandle.resize(.start, .middle)
        let anchoredSquare = square.width == square.height
            && near(handles.position(of: opposite), squareHandles.position(of: opposite))
        let anchoredCircle = circle.width == 80 && circle.height == 80
            && near(ovalHandles.position(of: leftEdge), circleHandles.position(of: leftEdge))
        let equalSides = anchoredSquare && anchoredCircle
        let proportionalImage = checksProportionalImage()
        let passed = proportionalImage && anchored && follows && separateCorners && rotate && reloaded && hitTargets && cornerGeometry && polygonHandles && equalSides
        let detail = "Anchored resize: \(anchored && follows). Corners: \(separateCorners). Rotation: \(rotate). Reload: \(reloaded). Hit targets: \(hitTargets). Linked corners and polygon: \(cornerGeometry). Polygon handles: \(polygonHandles). Equal sides: \(equalSides). Proportional image: \(proportionalImage)."
        return ProbeResult("Selection handles", passed, detail)
    }

    static func checkArtboardResizeSnapping() -> ProbeResult {
        let board = CGSize(width: 200, height: 120)
        let viewport = CanvasViewport(scale: 1.5, origin: CGPoint(x: 18, y: 29))
        let rectangle = CanvasObject(kind: .rectangle, x: 5, y: 6, width: 188, height: 108)
        let handles = ShapeHandles(object: rectangle, viewport: viewport)
        let cases: [(ShapeHandle, ShapeHandle, CGPoint)] = [
            (.resize(.start, .start), .resize(.end, .end), .zero),
            (.resize(.end, .start), .resize(.start, .end), CGPoint(x: 200, y: 0)),
            (.resize(.start, .end), .resize(.end, .start), CGPoint(x: 0, y: 120)),
            (.resize(.end, .end), .resize(.start, .start), CGPoint(x: 200, y: 120))
        ]
        let allCorners = cases.allSatisfy { active, fixed, target in
            let snapped = handles.snappingResize(active, to: board, constrainSize: false, retaining: nil)
            let result = ShapeHandles(object: snapped.object, viewport: viewport)
            return snapped.snap?.x == target.x && snapped.snap?.y == target.y
                && near(result.position(of: active), viewport.viewPoint(at: target))
                && near(result.position(of: fixed), handles.position(of: fixed))
        }

        var image = CanvasObject(kind: .image, x: 112, y: 76, width: 80, height: 40)
        image.raster = RasterReference(id: UUID(), format: .jpeg, width: 400, height: 200,
                                       sha256: String(repeating: "0", count: 64))
        let active = ShapeHandle.resize(.end, .end)
        let fixed = ShapeHandle.resize(.start, .start)
        let photoHandles = ShapeHandles(object: image, viewport: CanvasViewport())
        let corner = photoHandles.snappingResize(active, to: board, constrainSize: true, retaining: nil)
        let cornerHandles = ShapeHandles(object: corner.object, viewport: CanvasViewport())
        let preserved = abs(corner.object.width / corner.object.height - 2) < 0.000_001
            && corner.snap?.x == 200 && corner.snap?.y == 120
            && near(cornerHandles.position(of: fixed), photoHandles.position(of: fixed))

        image.y = 74
        let single = ShapeHandles(object: image, viewport: CanvasViewport())
            .snappingResize(active, to: board, constrainSize: true, retaining: nil)
        let oneEdge = single.snap?.x == 200 && single.snap?.y == nil
            && abs(single.object.width / single.object.height - 2) < 0.000_001
        return ProbeResult("Resize snaps to artboard edges", allCorners && preserved && oneEdge,
                           "Four corners: \(allCorners). Proportional corner: \(preserved). One reachable edge: \(oneEdge).")
    }

    private static func checksProportionalImage() -> Bool {
        var image = CanvasObject(kind: .image, x: 15, y: 30, width: 120, height: 75)
        image.raster = RasterReference(id: UUID(), format: .jpeg, width: 400, height: 200,
                                       sha256: String(repeating: "0", count: 64))
        let viewport = CanvasViewport(scale: 0.75, origin: CGPoint(x: 8, y: 12))
        let right = ShapeHandle.resize(.end, .middle)
        let left = ShapeHandle.resize(.start, .middle)
        let handles = ShapeHandles(object: image, viewport: viewport)
        let drag = CGPoint(x: 45, y: 0)
        let resized = handles.editing(right, by: drag, constrainSize: true)
        let free = handles.editing(right, by: drag)
        let collapsed = handles.editing(right, by: CGPoint(x: -500, y: 0), constrainSize: true)
        guard resized.width == 180, resized.height == 90, free.height == 75,
              collapsed.width == 2, collapsed.height == 1,
              near(handles.position(of: left), ShapeHandles(object: resized, viewport: viewport).position(of: left))
        else { return false }

        guard var cropped = image.cropped(to: RasterCrop(left: 0.25)) else { return false }
        cropped.rotation = 37
        cropped.flippedHorizontally = true
        let corner = ShapeHandle.resize(.end, .end)
        let opposite = ShapeHandle.resize(.start, .start)
        let cropHandles = ShapeHandles(object: cropped, viewport: viewport)
        let moved = cropHandles.editing(corner, by: CGPoint(x: -20, y: 31), constrainSize: true)
        let movedHandles = ShapeHandles(object: moved, viewport: viewport)
        return abs(moved.width / moved.height - 1.5) < 0.000_001
            && moved.raster == cropped.raster
            && near(cropHandles.position(of: opposite), movedHandles.position(of: opposite))
    }

    private static func checksCornerGeometry() -> Bool {
        var rectangle = CanvasObject(kind: .rectangle, x: 0, y: 0, width: 100, height: 80)
        rectangle.linkRectangleCorners(true)
        let handles = ShapeHandles(object: rectangle, viewport: CanvasViewport())
        let rounded = handles.editing(.round(.topLeft), by: CGPoint(x: 24, y: 24))
        var board = Artboard(id: UUID(), width: 200, height: 120, objects: [rectangle])
        guard rounded.uniformCornerRadius == 24, board.applyShapeTransform(rounded),
              board.objects[0].uniformCornerRadius == 24 else { return false }
        rectangle = rounded
        rectangle.linkRectangleCorners(false)
        rectangle.setRectangleRadius(10, at: .bottomRight)
        guard rectangle.uniformCornerRadius == nil, rectangle.rectangleRadii.topLeft == 24,
              rectangle.rectangleRadii.bottomRight == 10, reloads(rectangle) else { return false }

        var shape = CanvasObject(kind: .polygon, x: 0, y: 0, width: 100, height: 80)
        var polygon = PolygonSettings(sides: 3)
        shape.polygon = polygon
        let sample = CGPoint(x: 3, y: 3)
        let triangle = !shape.documentPath.contains(sample)
            && shape.documentPath.contains(CGPoint(x: 50, y: 70))
        polygon.setSides(4)
        shape.polygon = polygon
        let fourCorners = shape.documentPath.contains(sample)
        polygon.linkCorners(false)
        polygon.individualRadii?[0] = 24
        shape.polygon = polygon
        let separate = !shape.documentPath.contains(sample)
            && shape.documentPath.contains(CGPoint(x: 97, y: 3))
        polygon.setSides(5)
        shape.polygon = polygon
        return triangle && fourCorners && separate && polygon.individualRadii?.count == 5 && reloads(shape)
    }

    private static func checksPolygonHandles() -> Bool {
        var shape = CanvasObject(kind: .polygon, x: 0, y: 0, width: 200, height: 160)
        guard var polygon = shape.polygon else { return false }
        polygon.setSides(3)
        shape.polygon = polygon
        let canvas = CanvasViewport()
        let top = ShapeHandle.roundPolygon(0)
        let linked = ShapeHandles(object: shape, viewport: canvas)
        let drag = CGPoint(x: 0, y: 12)
        let rounded = linked.editing(top, by: drag)
        guard linked.handles.contains(top), linked.target(at: linked.position(of: top)) == top,
              rounded.polygon?.cornerRadius == 12, rounded.polygon?.individualRadii == nil else { return false }

        polygon.linkCorners(false)
        shape.polygon = polygon
        let independent = ShapeHandles(object: shape, viewport: canvas).editing(top, by: drag)
        var board = Artboard(id: UUID(), width: 300, height: 240, objects: [shape])
        guard independent.polygon?.individualRadii == [12, 0, 0],
              board.applyShapeTransform(independent),
              board.objects[0].polygon == independent.polygon else { return false }

        polygon.setSides(64)
        shape.polygon = polygon
        let dense = ShapeHandles(object: shape, viewport: canvas)
        let grabbers = dense.handles.filter {
            if case .roundPolygon = $0 { return true }
            return false
        }
        let targetsAreDistinct = grabbers.allSatisfy { dense.target(at: dense.position(of: $0)) == $0 }
        return !grabbers.isEmpty && targetsAreDistinct && reloads(board.objects[0])
    }

    private static func checksHitTargets(_ handles: ShapeHandles) -> Bool {
        guard handles.handles.allSatisfy({ handles.target(at: handles.position(of: $0)) == $0 }) else {
            return false
        }
        let resize = ShapeHandle.resize(.start, .start)
        let round = ShapeHandle.round(.topLeft)
        let corner = handles.position(of: resize)
        let rounding = handles.position(of: round)
        let nearResize = CGPoint(x: corner.x + 7, y: corner.y + 7)
        let nearRound = CGPoint(x: rounding.x - 7, y: rounding.y - 7)
        let between = CGPoint(x: (corner.x + rounding.x) / 2, y: (corner.y + rounding.y) / 2)
        let small = ShapeHandles(object: handles.object, viewport: CanvasViewport(scale: 0.6))
        return handles.target(at: nearResize) == resize
            && handles.target(at: nearRound) == round
            && handles.target(at: between) == nil
            && !small.handles.contains(round)
    }

    private static func near(_ a: CGPoint, _ b: CGPoint) -> Bool {
        hypot(a.x - b.x, a.y - b.y) < 0.01
    }

    private static func reloads(_ object: CanvasObject) -> Bool {
        guard let data = try? JSONEncoder().encode(object),
              let reloaded = try? JSONDecoder().decode(CanvasObject.self, from: data) else { return false }
        return object == reloaded
    }
}
