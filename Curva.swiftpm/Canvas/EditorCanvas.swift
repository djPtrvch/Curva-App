import Foundation
import QuartzCore
import SwiftUI
import UIKit

struct CanvasZoom: Equatable {
    enum Mode: Equatable { case fit, actualSize }
    let id = UUID()
    var mode: Mode
}

enum CanvasGestureEdit {
    case cut(VectorKnife, artboardID: UUID, objectID: UUID)
    case erase(VectorEraser, artboardID: UUID, scope: UUID?)
    case addPath(CanvasObject, artboardID: UUID)
    case move([CanvasObject], focus: UUID)
    case transform(CanvasObject)
    case crop(original: CanvasObject, bounds: RasterCrop)
    case warp(original: CanvasObject, replacement: CanvasObject)
    case guides(artboardID: UUID, aids: ArtboardAids)
}

typealias CanvasGestureHandler = (CanvasGestureEdit, @escaping (Bool) -> Void) -> Void

struct EditorCanvas: UIViewRepresentable {
    let artboard: Artboard
    let selection: Set<UUID>
    let scope: UUID?
    let selectingMultiple: Bool
    let editingGradient: Bool
    let gradientInteraction: (Bool) -> Void
    let maskInteraction: (Bool) -> Void
    let previewInspector: (CanvasObject) -> Void
    let images: [UUID: CGImage]
    let zoom: CanvasZoom
    let canEdit: Bool
    let select: (UUID?) -> Void
    let selectArea: (Set<UUID>) -> Void
    let pathMode: PathEditMode
    let drawingStroke: ShapeStroke
    let eraserDiameter: Double
    let showStrokeWidthPreview: Bool
    let penNodes: [PathNode]
    let appendPenNode: (PathNode) -> Void
    let closePen: () -> Void
    let selectedNodeIndex: Int?
    let pickNode: (Int) -> Void
    let commitGesture: CanvasGestureHandler
    let cropLayerID: UUID?
    let rasterSelectionLayerID: UUID?
    let rasterSelectionTool: RasterSelectionTool?
    let rasterSelection: RasterSelectionRegion?
    let lassoMode: LassoDrawingMode
    let rasterSelectionMode: RasterSelectionMode
    let selectionReset: UUID
    let originalURL: (RasterReference) async -> URL
    let maskBrushMode: MaskBrushMode?
    let maskBrushSize: Double
    let finishMaskStroke: (CanvasObject) -> Void
    let wandPending: (UUID, Bool) -> Void
    let showRasterSelection: (UUID, RasterSelectionTool, RasterSelectionRegion?) -> Void

    static func dismantleUIView(_ uiView: CanvasSurface, coordinator: ()) {
        uiView.cancelMaskWork()
    }

    func makeUIView(context: Context) -> CanvasSurface {
        CanvasSurface()
    }

    func updateUIView(_ view: CanvasSurface, context: Context) {
        view.update(
            artboard: artboard, selection: selection, scope: scope, selectingMultiple: selectingMultiple, editingGradient: editingGradient,
            gradientInteraction: gradientInteraction, maskInteraction: maskInteraction, previewInspector: previewInspector,
            images: images, zoom: zoom, canEdit: canEdit, select: select, selectArea: selectArea,
            pathMode: pathMode, drawingStroke: drawingStroke, eraserDiameter: eraserDiameter,
            showStrokeWidthPreview: showStrokeWidthPreview,
            penNodes: penNodes, appendPenNode: appendPenNode,
            closePen: closePen, selectedNodeIndex: selectedNodeIndex,
            pickNode: pickNode, commitGesture: commitGesture, cropLayerID: cropLayerID,
            rasterSelectionLayerID: rasterSelectionLayerID, rasterSelectionTool: rasterSelectionTool,
            rasterSelection: rasterSelection, lassoMode: lassoMode, rasterSelectionMode: rasterSelectionMode,
            selectionReset: selectionReset, originalURL: originalURL, maskBrushMode: maskBrushMode,
            maskBrushSize: maskBrushSize, finishMaskStroke: finishMaskStroke, wandPending: wandPending,
            showRasterSelection: showRasterSelection
        )
    }
}

final class CanvasSurface: UIView, UIGestureRecognizerDelegate {
    private enum Drag {
        case objects([CanvasObject], focus: UUID)
        case marquee(CGPoint)
        case gradient(CanvasObject, GradientHandle, gripOffset: CGFloat)
        case rasterMask(RasterMaskHandles, GradientHandle, gripOffset: CGFloat)
        case lasso(CanvasObject)
        case transform(ShapeHandles, ShapeHandle)
        case crop(RasterCropHandles, RasterCropHandles.Handle)
        case guide(ArtboardGuide)
        case pen(CGPoint)
        case freehand(ShapeStroke)
        case erase(CGFloat)
        case knife(CGPoint)
        case warp(PathWarp, Int, CanvasObject)
        case node(PathHandles, PathHandles.Target)
    }

    private var pathMode: PathEditMode = .select
    private var drawingStroke = ShapeStroke()
    private var eraserDiameter = 120.0
    private var showStrokeWidthPreview = false
    private var penNodes: [PathNode] = []
    private var penPreview: PathNode?
    private var freehandStroke = PencilStroke()
    private var appendPenNode: ((PathNode) -> Void)?
    private var closePen: (() -> Void)?
    private var selectedNodeIndex: Int?
    private var pickNode: ((Int) -> Void)?
    private var artboard: Artboard?
    private var selection: Set<UUID> = []
    private var scope: UUID?
    private var selectingMultiple = false
    private var editingGradient = false
    private var cropLayerID: UUID?
    private var rasterSelectionLayerID: UUID?
    private var rasterSelectionTool: RasterSelectionTool?
    private var rasterSelection: RasterSelectionRegion?
    private var showRasterSelection: ((UUID, RasterSelectionTool, RasterSelectionRegion?) -> Void)?
    private var lassoDraft: [PathPoint] = []
    private var lassoMode = LassoDrawingMode.freehand
    private var magneticPixels: (source: CGImage, pixels: RasterSelectionPixels)?
    private var lastLassoTouch: PathPoint?
    private var rasterSelectionMode = RasterSelectionMode.replace
    private var wandPending: ((UUID, Bool) -> Void)?
    private var originalURL: ((RasterReference) async -> URL)?
    private var maskBrushMode: MaskBrushMode?
    private var maskBrushSize = 48.0
    private var finishMaskStroke: ((CanvasObject) -> Void)?
    private let correctionIndicator = UIActivityIndicatorView(style: .medium)
    private var correcting: CanvasObject?
    private var correctionTask: Task<Void, Never>?
    private var correctionID = UUID()
    private var brushDraft: (original: CanvasObject, stroke: MaskBrushStroke)?
    private var wandSession = UUID()
    private var lastWandRequest: UUID?
    private var selectionAccumulator: RasterSelectionRegion?
    private var selectionReset: UUID?
    private let selectionOutline = RasterSelectionOutline()
    private var wandTask: Task<Void, Never>?
    private var gradientInteraction: ((Bool) -> Void)?
    private var maskInteraction: ((Bool) -> Void)?
    private var previewInspector: ((CanvasObject) -> Void)?
    private var images: [UUID: CGImage] = [:]
    private var adjustedRasters = CanvasRasterPreviews()
    private var zoom: CanvasZoom?
    private var viewport = CanvasViewport()
    private var viewportSize: CGSize = .zero
    private var fitting = true
    private var navigationSample: CanvasNavigationSample?
    private var canEdit = true
    private var drag: Drag?
    private var radialDrag: (base: CanvasObject, latest: CanvasObject, origin: CGPoint, modifiesAspect: Bool)?
    private var singlePanStart: CGPoint?
    private var holdStart: CGPoint?
    private var previews: [UUID: CanvasObject] = [:]
    private var previewAids: ArtboardAids?
    private var marquee: CGRect?
    private var knifeEnd: CGPoint?
    private var warpPreview: PathWarp?
    private var savedWarp: (object: CanvasObject, cage: PathWarp)?
    private var snapping: CanvasSnap?
    private var snapResult: CanvasSnap.Result?
    private var select: ((UUID?) -> Void)?
    private var selectArea: ((Set<UUID>) -> Void)?
    private var commitGesture: CanvasGestureHandler?
    private var pendingGestureID: UUID?

    private lazy var doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapCanvas(_:)))
    private lazy var holdMarquee = UILongPressGestureRecognizer(target: self, action: #selector(markByHolding(_:)))
    private lazy var singlePan = UIPanGestureRecognizer(target: self, action: #selector(dragOne(_:)))
    private lazy var resizeGesture = ResizeGesture(target: self, action: #selector(resizeShape(_:)))
    private lazy var twoPan = UIPanGestureRecognizer(target: self, action: #selector(navigateCanvas(_:)))
    private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(navigateCanvas(_:)))

    init() {
        super.init(frame: .zero)
        backgroundColor = CurvaTheme.workspace
        selectionOutline.install(on: layer)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = "Artboard"
        accessibilityHint = "Tap to select. Use the Transform inspector to set position, size, and rotation."

        holdMarquee.minimumPressDuration = 0.32
        holdMarquee.allowableMovement = 8
        holdMarquee.delegate = self
        singlePan.require(toFail: holdMarquee)
        singlePan.maximumNumberOfTouches = 1
        singlePan.delegate = self
        resizeGesture.delegate = self
        resizeGesture.startsOnHandle = { [weak self] point in
            guard let self else { return false }
            return self.resizeTarget(at: point) != nil || self.radialTarget(at: point) != nil
        }
        twoPan.minimumNumberOfTouches = 2
        twoPan.maximumNumberOfTouches = 2
        twoPan.delegate = self
        pinch.delegate = self

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapCanvas(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        tap.require(toFail: singlePan)
        tap.require(toFail: resizeGesture)
        tap.require(toFail: holdMarquee)
        addGestureRecognizer(holdMarquee)
        tap.require(toFail: doubleTap)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(tap)
        addGestureRecognizer(singlePan)
        addGestureRecognizer(resizeGesture)
        addGestureRecognizer(twoPan)
        addGestureRecognizer(pinch)
    }

    required init?(coder: NSCoder) { return nil }

    func update(
        artboard: Artboard, selection: Set<UUID>, scope: UUID?, selectingMultiple: Bool, editingGradient: Bool,
        gradientInteraction: @escaping (Bool) -> Void, maskInteraction: @escaping (Bool) -> Void,
        previewInspector: @escaping (CanvasObject) -> Void,
        images: [UUID: CGImage], zoom: CanvasZoom, canEdit: Bool,
        select: @escaping (UUID?) -> Void, selectArea: @escaping (Set<UUID>) -> Void,
        pathMode: PathEditMode, drawingStroke: ShapeStroke, eraserDiameter: Double,
        showStrokeWidthPreview: Bool, penNodes: [PathNode],
        appendPenNode: @escaping (PathNode) -> Void, closePen: @escaping () -> Void,
        selectedNodeIndex: Int?, pickNode: @escaping (Int) -> Void, commitGesture: @escaping CanvasGestureHandler,
        cropLayerID: UUID? = nil, rasterSelectionLayerID: UUID? = nil, rasterSelectionTool: RasterSelectionTool? = nil,
        rasterSelection: RasterSelectionRegion? = nil, lassoMode: LassoDrawingMode = .freehand,
        rasterSelectionMode: RasterSelectionMode = .replace, selectionReset: UUID? = nil,
        originalURL: ((RasterReference) async -> URL)? = nil, maskBrushMode: MaskBrushMode? = nil,
        maskBrushSize: Double = 48, finishMaskStroke: ((CanvasObject) -> Void)? = nil,
        wandPending: ((UUID, Bool) -> Void)? = nil,
        showRasterSelection: ((UUID, RasterSelectionTool, RasterSelectionRegion?) -> Void)? = nil
    ) {
        let changedBoard = self.artboard?.id != artboard.id
        let reset = changedBoard || self.zoom != zoom
            || self.artboard?.width != artboard.width || self.artboard?.height != artboard.height
        let changedRasterTool = self.rasterSelectionLayerID != rasterSelectionLayerID
            || self.rasterSelectionTool != rasterSelectionTool || self.lassoMode != lassoMode
            || self.selectionReset != selectionReset
        let changedMode = self.pathMode != pathMode || self.scope != scope || self.selectingMultiple != selectingMultiple
            || self.cropLayerID != cropLayerID || changedRasterTool
        let changedGradient = self.editingGradient != editingGradient
        let redraw = self.rasterSelection != rasterSelection || self.artboard != artboard || self.selection != selection || reset || changedMode || changedGradient
            || self.showStrokeWidthPreview != showStrokeWidthPreview
            || (showStrokeWidthPreview && (self.drawingStroke != drawingStroke || self.eraserDiameter != eraserDiameter))
            || self.penNodes != penNodes || self.selectedNodeIndex != selectedNodeIndex
            || self.images.count != images.count || images.contains { self.images[$0.key] !== $0.value }
        if self.maskBrushMode != maskBrushMode || changedBoard || self.selection != selection || !canEdit
            || (correcting.map { !artboard.objects.contains($0) } ?? false)
            || (brushDraft.map { !artboard.objects.contains($0.original) } ?? false) {
            cancelCorrection()
            brushDraft = nil
            setNeedsDisplay()
        }
        self.originalURL = originalURL
        self.maskBrushMode = maskBrushMode
        self.maskBrushSize = maskBrushSize
        self.finishMaskStroke = finishMaskStroke
        if changedBoard { pendingGestureID = nil }
        if changedBoard || self.pathMode != pathMode || self.selection != selection { savedWarp = nil }
        self.pathMode = pathMode
        self.drawingStroke = drawingStroke
        self.eraserDiameter = eraserDiameter
        self.showStrokeWidthPreview = showStrokeWidthPreview
        self.penNodes = penNodes
        self.appendPenNode = appendPenNode
        self.closePen = closePen
        self.selectedNodeIndex = selectedNodeIndex
        self.pickNode = pickNode
        accessibilityHint = switch pathMode {
        case .pen: "Tap to add a point. Drag to add a point with curve handles."
        case .pencil, .brush: "Draw a freehand path with one finger. Lift to finish the stroke."
        case .nodes: "Double-tap a segment to add a point. Tap a point to select it, or drag to move it."
        case .eraser: "Tap or drag across a vector shape or stroke to erase it."
        case .knife: "Drag a straight cut across the selected vector object."
        case .warp: "Drag a corner to warp the selected contour."
        case .select: "Tap an object to select it or drag to move it. Hold and drag from empty space to select multiple objects."
        }
        self.artboard = artboard
        self.selection = selection
        self.scope = scope
        self.selectingMultiple = selectingMultiple
        self.editingGradient = editingGradient
        self.cropLayerID = cropLayerID
        if changedRasterTool || changedBoard {
            wandTask?.cancel()
            wandTask = nil
            wandSession = UUID()
            lastWandRequest = nil
            selectionAccumulator = rasterSelection
            self.selectionReset = selectionReset
            magneticPixels = nil
        }
        self.rasterSelectionLayerID = rasterSelectionLayerID
        self.rasterSelectionTool = rasterSelectionTool
        self.rasterSelection = rasterSelection
        self.lassoMode = lassoMode
        self.rasterSelectionMode = rasterSelectionMode
        self.wandPending = wandPending
        self.showRasterSelection = showRasterSelection
        if cropLayerID != nil { accessibilityHint = "Drag a corner or edge of the crop frame to trim or restore the image." }
        if rasterSelectionTool == .lasso {
            accessibilityHint = lassoMode == .polygon
                ? "Tap to add each vertex. Tap the first point or double-tap to close."
                : "Trace a region of the image."
        }
        if rasterSelectionTool == .wand { accessibilityHint = "Tap a color to select adjacent pixels." }
        self.gradientInteraction = gradientInteraction
        self.maskInteraction = maskInteraction
        self.previewInspector = previewInspector
        self.images = images
        adjustedRasters.update(artboard: artboard, images: images) { [weak self] in
            self?.setNeedsDisplay()
        }
        self.zoom = zoom
        self.canEdit = canEdit
        self.select = select
        self.selectArea = selectArea
        self.commitGesture = commitGesture
        if reset || changedMode {
            finishDrag()
        } else if changedGradient, case .gradient? = drag {
            finishDrag()
        }
        if reset { applyZoom() }
        clearCommittedPreview()
        if redraw { setNeedsDisplay() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != viewportSize, bounds.width > 0, bounds.height > 0 else { return }
        let oldSize = viewportSize
        viewportSize = bounds.size
        if fitting || oldSize == .zero {
            applyZoom()
        } else {
            viewport.origin.x += (bounds.width - oldSize.width) / 2
            viewport.origin.y += (bounds.height - oldSize.height) / 2
            constrainViewport()
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let artboard, let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        context.translateBy(x: viewport.origin.x, y: viewport.origin.y)
        context.scaleBy(x: viewport.scale, y: viewport.scale)
        let page = CGRect(origin: .zero, size: artboardSize(artboard))
        try? SceneRenderer.draw(
            artboard, in: context, background: artboard.background ?? .white,
            previews: previews, rasterPreview: adjustedRasters.image
        ) { reference in
            images[reference.id]
        }
        context.clip(to: page)
        if let draft = brushDraft, let last = draft.stroke.points.last, let raster = draft.original.raster {
            let frame = raster.sourceFrame(in: draft.original.localFrame)
            let w = CGFloat(draft.stroke.size) * frame.width / CGFloat(raster.width)
            let h = CGFloat(draft.stroke.size) * frame.height / CGFloat(raster.height)
            let ring = CGRect(x: frame.minX + CGFloat(last.x) * frame.width - w / 2,
                              y: frame.minY + CGFloat(last.y) * frame.height - h / 2, width: w, height: h)
            context.saveGState()
            context.concatenate(draft.original.documentTransform)
            context.setLineWidth(2 / viewport.scale)
            context.setStrokeColor(UIColor.black.cgColor)
            context.strokeEllipse(in: ring)
            context.setLineWidth(1 / viewport.scale)
            context.setStrokeColor(UIColor.white.cgColor)
            context.strokeEllipse(in: ring)
            context.restoreGState()
        }
        let hierarchy = LayerHierarchy(artboard.objects)
        let rows = hierarchy.rows()
        let crop = cropHandles(in: rows)
        if let crop, let reference = crop.object.raster, reference.crop != RasterCrop(),
           let image = images[reference.id] {
            let adjusted = adjustedRasters.image(crop.object.id, reference, image)
            crop.drawDiscardedArea(adjusted, in: context)
        }
        if let aids = previewAids ?? artboard.aids {
            CanvasAidOverlay.draw(aids, on: page, viewport: viewport, viewBounds: bounds, in: context)
        }

        let shapeHandles = shapeHandles(in: rows)
        if pathMode == .pen { drawPenDraft(in: context) }
        if case .freehand(let stroke)? = drag {
            context.saveGState()
            SceneRenderer.drawStroke(stroke, path: freehandStroke.preview, closed: false, in: context)
            context.restoreGState()
        }
        if case .erase(let width)? = drag {
            drawEraserSweep(width: width, in: context)
        }
        if case .knife(let start)? = drag, let knifeEnd {
            context.saveGState()
            context.setStrokeColor(CurvaTheme.selectionGray.cgColor)
            context.setLineWidth(1.5 / viewport.scale)
            context.setLineDash(phase: 0, lengths: [5 / viewport.scale, 4 / viewport.scale])
            context.move(to: start)
            context.addLine(to: knifeEnd)
            context.strokePath()
            context.restoreGState()
        }
        let pathHandles = nodeHandles(in: rows)
        pathHandles?.draw(in: context, scale: viewport.scale, selectedIndex: selectedNodeIndex)
        for id in selection where cropLayerID == nil && pathMode != .pen && pathMode != .eraser && pathMode != .warp && !pathMode.drawsFreehand && id != shapeHandles?.object.id && id != pathHandles?.object.id {
            if let bounds = selectionBounds(for: id, hierarchy: hierarchy, rows: rows) {
                context.setStrokeColor(CurvaTheme.selectionGray.cgColor)
                context.setLineWidth(1 / viewport.scale)
                context.stroke(bounds.insetBy(dx: -4 / viewport.scale, dy: -4 / viewport.scale))
            }
        }
        drawRasterSelection(in: context)
        if let mask = rasterMaskHandles {
            let active: (handle: GradientHandle, offset: CGFloat)?
            if case .rasterMask(_, let handle, let offset)? = drag { active = (handle, offset) }
            else { active = nil }
            let occupied = shapeHandles.map { handles in handles.handles.map { handles.position(of: $0) } } ?? []
            drawVectorGrips(mask.grips(avoiding: occupied, dragging: active), in: context)
        } else if let object = gradientObject, let style = object.style {
            drawGradientHandles(object: object, style: style, shapeHandles: shapeHandles, in: context)
        }
        context.restoreGState()
        shapeHandles?.draw(in: context)
        if let snapResult {
            CanvasAidOverlay.drawSnap(snapResult, on: page, viewport: viewport, viewBounds: bounds, in: context)
        }
        crop?.draw(in: context)
        if pathMode == .warp {
            let activePreview: PathWarp? = selection.first.flatMap { id in
                previews[id] == nil ? nil : warpPreview
            }
            if let cage = activePreview ?? warpCage(in: rows)?.cage { drawWarp(cage, in: context) }
        }
        if artboard.aids?.rulersVisible ?? true {
            CanvasRulers.draw(viewport: viewport, viewBounds: bounds, page: page, in: context)
        }
        guideHandles?.draw(in: context)
        if let marquee {
            context.setFillColor(CurvaTheme.selectionGray.withAlphaComponent(0.12).cgColor)
            context.fill(marquee)
            context.setStrokeColor(CurvaTheme.selectionGray.cgColor)
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [5, 4])
            context.stroke(marquee)
        }
        drawStrokeWidthPreview(on: artboard, in: context)
    }

    private func warpCage(in rows: [LayerRow]) -> (cage: PathWarp, object: CanvasObject)? {
        guard pathMode == .warp, selection.count == 1, let id = selection.first,
              let row = rows.first(where: { $0.id == id }), !row.hidden, !row.locked else { return nil }
        if let savedWarp, savedWarp.object == row.object { return (savedWarp.cage, row.object) }
        guard let cage = PathWarp(object: row.object) else { return nil }
        return (cage, row.object)
    }

    private func drawWarp(_ cage: PathWarp, in context: CGContext) {
        let corners = cage.documentCorners.map { viewport.viewPoint(at: $0) }
        guard let first = corners.first else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(CurvaTheme.selectionGray.cgColor)
        context.setLineWidth(1.5)
        context.setLineDash(phase: 0, lengths: [5, 4])
        context.move(to: first)
        for corner in corners.dropFirst() { context.addLine(to: corner) }
        context.closePath()
        context.strokePath()
        context.setLineDash(phase: 0, lengths: [])
        let radius: CGFloat = 5
        context.setFillColor(UIColor.white.cgColor)
        for corner in corners {
            let frame = CGRect(x: corner.x - radius, y: corner.y - radius, width: radius * 2, height: radius * 2)
            context.fillEllipse(in: frame)
            context.strokeEllipse(in: frame)
        }
    }

    private func drawStrokeWidthPreview(on artboard: Artboard, in context: CGContext) {
        guard showStrokeWidthPreview, pathMode.drawsFreehand || pathMode == .eraser else { return }
        let size = artboardSize(artboard)
        let page = CGRect(origin: viewport.origin, size: CGSize(width: size.width * viewport.scale,
                                                                  height: size.height * viewport.scale))
        let visible = page.intersection(bounds)
        guard !visible.isNull, !visible.isEmpty else { return }
        let width = pathMode == .eraser ? eraserDiameter : drawingStroke.width
        let diameter = CGFloat(width) * viewport.scale
        let circle = CGRect(x: visible.midX - diameter / 2, y: visible.midY - diameter / 2,
                            width: diameter, height: diameter)
        context.saveGState()
        defer { context.restoreGState() }
        let color = pathMode == .eraser ? CurvaTheme.selectionGray.withAlphaComponent(0.5).cgColor :
            (drawingStroke.customColor?.cgColor ?? drawingStroke.color.cgColor)
        context.setFillColor(color)
        context.fillEllipse(in: circle)
        context.setStrokeColor(UIColor.black.withAlphaComponent(0.65).cgColor)
        context.setLineWidth(1)
        context.strokeEllipse(in: circle.insetBy(dx: -1, dy: -1))
        context.setStrokeColor(UIColor.white.cgColor)
        context.strokeEllipse(in: circle)
    }

    private func drawEraserSweep(width: CGFloat, in context: CGContext) {
        guard let last = freehandStroke.points.last else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if freehandStroke.points.count > 1 {
            let path = freehandStroke.preview.copy(strokingWithWidth: width, lineCap: .round,
                                                   lineJoin: .round, miterLimit: 4)
            context.addPath(path)
            context.setFillColor(CurvaTheme.selectionGray.withAlphaComponent(0.28).cgColor)
            context.fillPath()
        }
        let circle = CGRect(x: last.x - width / 2, y: last.y - width / 2, width: width, height: width)
        context.setLineWidth(1.5 / viewport.scale)
        context.setStrokeColor(CurvaTheme.selectionGray.cgColor)
        context.strokeEllipse(in: circle)
    }

    private func cropHandles(in rows: [LayerRow], usePreview: Bool = true) -> RasterCropHandles? {
        guard let cropLayerID, selection.contains(cropLayerID),
              let row = rows.first(where: { $0.id == cropLayerID }),
              !row.hidden, !row.locked, row.object.raster != nil else { return nil }
        let object = (usePreview ? previews[cropLayerID] : nil) ?? row.object
        return RasterCropHandles(object: object, viewport: viewport)
    }

    private func shapeHandles(in rows: [LayerRow]) -> ShapeHandles? {
        guard pathMode == .select, cropLayerID == nil, !selectingMultiple,
              selection.count == 1, let id = selection.first, id != scope,
              let selected = rows.first(where: { $0.id == id }), !selected.hidden, !selected.locked,
              selected.object.kind != .group else { return nil }
        return ShapeHandles(object: previews[id] ?? selected.object, viewport: viewport)
    }

    private func nodeHandles(in rows: [LayerRow], usePreview: Bool = true) -> PathHandles? {
        guard pathMode == .nodes, selection.count == 1, let id = selection.first,
              let row = rows.first(where: { $0.id == id }), !row.hidden, !row.locked else { return nil }
        let object = (usePreview ? previews[id] : nil) ?? row.object
        guard let path = object.vectorPath else { return nil }
        return PathHandles(object: object, path: path)
    }

    private func drawPenDraft(in context: CGContext) {
        var nodes = penNodes
        if let penPreview { nodes.append(penPreview) }
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(CurvaTheme.orange.cgColor)
        context.setLineWidth(2 / viewport.scale)
        context.addPath(VectorPath.makePath(nodes, closed: false))
        context.strokePath()
        let radius = 4 / viewport.scale
        for (index, node) in nodes.enumerated() {
            let point = node.anchor.cgPoint
            let canClose = index == 0 && penNodes.count >= 3
            let size = canClose ? radius * 1.5 : radius
            let marker = CGRect(x: point.x - size, y: point.y - size, width: size * 2, height: size * 2)
            context.setFillColor(CurvaTheme.yellow.cgColor)
            if canClose { context.fillEllipse(in: marker) }
            else { context.fill(marker) }
            if let outgoing = node.outgoing?.cgPoint {
                context.move(to: point)
                context.addLine(to: outgoing)
                context.strokePath()
            }
        }
    }

    private func shapeTarget(at point: CGPoint) -> (ShapeHandles, ShapeHandle)? {
        guard let artboard,
              let handles = shapeHandles(in: LayerHierarchy(artboard.objects).rows()),
              let handle = handles.target(at: point) else { return nil }
        return (handles, handle)
    }

    private func resizeTarget(at point: CGPoint) -> (ShapeHandles, ShapeHandle)? {
        guard rasterSelectionTool == nil, guideHandles?.marker(at: point) == nil,
              let target = shapeTarget(at: point), case .resize = target.1 else { return nil }
        return target
    }

    private var gradientObject: CanvasObject? {
        guard editingGradient, rasterSelectionTool == nil, !selectingMultiple,
              selection.count == 1, let id = selection.first, let artboard,
              let row = LayerHierarchy(artboard.objects).rows().first(where: { $0.id == id }),
              !row.hidden, !row.locked else { return nil }
        let displayed = previews[id] ?? row.object
        return displayed.style?.fill.gradientFill == true ? displayed : nil
    }

    private func drawGradientHandles(
        object: CanvasObject, style: LayerStyle, shapeHandles: ShapeHandles?, in context: CGContext
    ) {
        let dragging: (handle: GradientHandle, offset: CGFloat)?
        if case .gradient(_, let handle, let offset)? = drag {
            dragging = (handle, offset)
        } else {
            dragging = nil
        }
        let grips = gradientGrips(object: object, style: style, avoiding: shapeHandles, dragging: dragging)
        drawVectorGrips(grips, in: context)
    }

    private func drawVectorGrips(_ grips: GradientVectorGrips, in context: CGContext) {
        let start = viewport.documentPoint(at: grips.start)
        let end = viewport.documentPoint(at: grips.end)
        let center = viewport.documentPoint(at: grips.center)

        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(CurvaTheme.red.cgColor)
        context.setLineWidth(1.5 / viewport.scale)
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()

        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = min(16 / viewport.scale, hypot(end.x - start.x, end.y - start.y) / 3)
        let halfOpening = CGFloat.pi / 4
        for offset in [-halfOpening, halfOpening] {
            let arrowAngle = angle + offset
            context.move(to: end)
            context.addLine(to: CGPoint(x: end.x - cos(arrowAngle) * headLength,
                                        y: end.y - sin(arrowAngle) * headLength))
        }
        context.strokePath()

        let radius = 5 / viewport.scale
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: rect)
        context.strokeEllipse(in: rect)
    }

    private func gradientGrips(
        object: CanvasObject, style: LayerStyle, avoiding shapeHandles: ShapeHandles?,
        dragging: (handle: GradientHandle, offset: CGFloat)? = nil
    ) -> GradientVectorGrips {
        let geometry = GradientGeometry(frame: object.localFrame, value: style.gradient)
        let transform = object.documentTransform
        func onScreen(_ point: CGPoint) -> CGPoint {
            viewport.viewPoint(at: point.applying(transform))
        }
        let start = onScreen(geometry.vectorStart(mode: style.fill, gradient: style.gradient))
        let center = onScreen(geometry.center)
        let end = onScreen(geometry.location(of: .direction, mode: style.fill, gradient: style.gradient))
        let occupied = shapeHandles.map { handles in handles.handles.map { handles.position(of: $0) } } ?? []
        return GradientVectorGrips(start: start, center: center, end: end, avoiding: occupied, dragging: dragging)
    }

    private func gradientTarget(at screen: CGPoint) -> (CanvasObject, GradientHandle, CGFloat)? {
        guard let object = gradientObject, let style = object.style else { return nil }
        let handles = ShapeHandles(object: object, viewport: viewport)
        let grips = gradientGrips(object: object, style: style, avoiding: handles)
        let centerDistance = hypot(screen.x - grips.center.x, screen.y - grips.center.y)
        let endDistance = hypot(screen.x - grips.end.x, screen.y - grips.end.y)
        guard min(centerDistance, endDistance) <= 12 else { return nil }
        if centerDistance <= endDistance { return (object, .center, grips.centerOffset) }
        return (object, .direction, grips.endOffset)
    }

    private var rasterMaskHandles: RasterMaskHandles? {
        guard pathMode == .select, cropLayerID == nil, rasterSelectionTool == nil,
              !selectingMultiple, selection.count == 1,
              let id = selection.first, let artboard,
              let row = LayerHierarchy(artboard.objects).rows().first(where: { $0.id == id }),
              !row.hidden, !row.locked, let mask = row.object.raster?.layerMask,
              !mask.bypassed, mask.shape != .lasso, mask.shape != .wand, mask.shape != .foreground else { return nil }
        return RasterMaskHandles(object: row.object, mask: mask, viewport: viewport)
    }

    private func rasterMaskTarget(at screen: CGPoint) -> (RasterMaskHandles, GradientHandle, CGFloat)? {
        guard let mask = rasterMaskHandles else { return nil }
        let handles = ShapeHandles(object: mask.object, viewport: viewport)
        let occupied = handles.handles.map { handles.position(of: $0) }
        let grips = mask.grips(avoiding: occupied)
        let centerDistance = hypot(screen.x - grips.center.x, screen.y - grips.center.y)
        let endDistance = hypot(screen.x - grips.end.x, screen.y - grips.end.y)
        guard min(centerDistance, endDistance) <= 12 else { return nil }
        if centerDistance <= endDistance { return (mask, .center, grips.centerOffset) }
        return (mask, .direction, grips.endOffset)
    }

    private func radialTarget(at point: CGPoint) -> Drag? {
        guard guideHandles?.marker(at: point) == nil else { return nil }
        if let (handles, handle, offset) = rasterMaskTarget(at: point), handle == .direction,
           handles.mask.shape == .radial {
            return .rasterMask(handles, .direction, gripOffset: offset)
        }
        if let (object, handle, offset) = gradientTarget(at: point), handle == .direction,
           object.style?.fill == .radial {
            return .gradient(object, .direction, gripOffset: offset)
        }
        return nil
    }

    private func selectionBounds(for id: UUID, hierarchy: LayerHierarchy, rows: [LayerRow]) -> CGRect? {
        guard let selected = rows.first(where: { $0.id == id }), !selected.hidden else { return nil }
        if selected.object.kind != .group {
            return (previews[id] ?? selected.object).decoratedPathBounds
        }
        let descendants = hierarchy.descendants(of: id)
        let bounds = rows
            .filter { descendants.contains($0.id) && !$0.hidden && $0.object.kind != .group }
            .reduce(CGRect.null) { $0.union((previews[$1.id] ?? $1.object).decoratedPathBounds) }
        return bounds.isNull ? nil : bounds
    }

    private func applyZoom() {
        guard let artboard, let zoom, bounds.width > 0, bounds.height > 0 else { return }
        fitting = zoom.mode == .fit
        viewport.fit(
            artboard: artboardSize(artboard), in: bounds.size,
            scale: fitting ? nil : 1
        )
    }

    private func artboardSize(_ artboard: Artboard) -> CGSize {
        CGSize(width: CGFloat(artboard.width), height: CGFloat(artboard.height))
    }

    private func hitTestObject(at location: CGPoint) -> CanvasObject? {
        guard let artboard else { return nil }
        let point = viewport.documentPoint(at: location)
        guard CGRect(origin: .zero, size: artboardSize(artboard)).contains(point) else { return nil }
        return LayerHierarchy(artboard.objects).canvasObject(at: point, in: scope,
                                                             tolerance: 10 / viewport.scale)
    }

    private func objectsInArea(_ area: CGRect) -> Set<UUID> {
        guard let artboard else { return [] }
        let start = viewport.documentPoint(at: area.origin)
        let rect = CGRect(origin: start, size: CGSize(width: area.width / viewport.scale, height: area.height / viewport.scale))
            .intersection(CGRect(origin: .zero, size: artboardSize(artboard)))
        guard !rect.isNull else { return [] }
        let hierarchy = LayerHierarchy(artboard.objects)
        var ids = Set<UUID>()
        for row in hierarchy.rows() where !row.hidden && !row.locked && row.object.kind != .group {
            if rect.intersects(row.object.decoratedPathBounds.insetBy(dx: -1, dy: -1)),
               let id = hierarchy.selectableAncestor(of: row.id, in: scope) {
                ids.insert(id)
            }
        }
        return ids
    }

    private var guideHandles: CanvasGuideHandles? {
        guard let artboard else { return nil }
        let aids = previewAids ?? artboard.aids ?? ArtboardAids()
        return CanvasGuideHandles(aids: aids, viewport: viewport, bounds: bounds,
                                  pageSize: artboardSize(artboard))
    }

    @objc private func doubleTapCanvas(_ gesture: UITapGestureRecognizer) {
        if rasterSelectionTool == .lasso, lassoMode == .polygon {
            if canEdit { placeLassoVertex(at: gesture.location(in: self), close: true) }
            return
        }
        guard canEdit, pendingGestureID == nil, drag == nil, navigationSample == nil,
              let artboard else { return }
        let location = gesture.location(in: self)
        switch pathMode {
        case .nodes:
            guard let handles = insertionHandles(at: location, artboard: artboard),
                  let edited = handles.inserting(at: viewport.documentPoint(at: location), scale: viewport.scale)
            else { return }
            previews = [edited.id: edited]
            submit(.transform(edited))
            setNeedsDisplay()
        case .select:
            if guideHandles?.target(at: location) != nil {
                editGuide(at: location, on: artboard)
            } else if let object = textFrame(at: location, on: artboard),
                      let fitted = TextRenderer.fittedFrame(for: object) {
                previews = [fitted.id: fitted]
                submit(.transform(fitted))
                setNeedsDisplay()
            }
        case .pen, .pencil, .brush, .eraser, .knife, .warp:
            break
        }
    }

    private func textFrame(at location: CGPoint, on artboard: Artboard) -> CanvasObject? {
        guard let handles = shapeHandles(in: LayerHierarchy(artboard.objects).rows()),
              let text = handles.object.text, text.baseline == nil, text.container == nil,
              !text.content.isEmpty else { return nil }
        let object = handles.object
        let local = viewport.documentPoint(at: location).applying(object.documentTransform.inverted())
        let frame = object.localFrame
        let tolerance = 10 / viewport.scale
        guard frame.insetBy(dx: -tolerance, dy: -tolerance).contains(local) else { return nil }
        let edgeDistance = min(abs(local.x - frame.minX), abs(local.x - frame.maxX),
                               abs(local.y - frame.minY), abs(local.y - frame.maxY))
        return edgeDistance <= tolerance ? object : nil
    }

    private func insertionHandles(at location: CGPoint, artboard: Artboard) -> PathHandles? {
        guard let handles = nodeHandles(in: LayerHierarchy(artboard.objects).rows(), usePreview: false),
              handles.path.nodeCount < VectorPath.maximumNodes else { return nil }
        let point = viewport.documentPoint(at: location)
        guard CGRect(origin: .zero, size: artboardSize(artboard)).contains(point),
              handles.target(at: point, scale: viewport.scale, anchorsOnly: true) == nil else { return nil }
        let stroke = handles.object.documentPath.copy(strokingWithWidth: 24 / viewport.scale,
                                                      lineCap: .round, lineJoin: .round, miterLimit: 4)
        return stroke.contains(point) ? handles : nil
    }

    private func editGuide(at point: CGPoint, on artboard: Artboard) {
        guard let guideHandles else { return }
        guard let target = guideHandles.target(at: point) else { return }
        var aids = guideHandles.aids
        switch target {
        case .add(let axis):
            guard aids.guides.count < ArtboardAids.maximumGuides else { return }
            let coordinate = guideHandles.coordinate(at: point, axis: axis)
            aids.guides.append(ArtboardGuide(axis: axis, position: coordinate))
            aids.showGuides = true
        case .remove(let id):
            aids.guides.removeAll { $0.id == id }
        }
        commitGuides(aids, on: artboard.id)
    }

    private func commitGuides(_ aids: ArtboardAids, on artboardID: UUID) {
        previewAids = aids
        submit(.guides(artboardID: artboardID, aids: aids))
        if pendingGestureID == nil { previewAids = nil }
        setNeedsDisplay()
    }

    private func finishPenPoint(_ node: PathNode) {
        if penNodes.count >= 3, let first = penNodes.first {
            let start = first.anchor.cgPoint
            let point = node.anchor.cgPoint
            if hypot(start.x - point.x, start.y - point.y) <= 12 / viewport.scale {
                closePen?()
                return
            }
        }
        appendPenNode?(node)
    }

    @objc private func tapCanvas(_ gesture: UITapGestureRecognizer) {
        guard canEdit, pendingGestureID == nil else { return }
        let location = gesture.location(in: self)
        if maskBrushMode != nil {
            paintMask(at: location, start: true, end: true)
            return
        }
        if rasterSelectionTool == .lasso, lassoMode == .polygon {
            placeLassoVertex(at: location)
            return
        }
        if rasterSelectionTool == .wand {
            guard let object = rasterSelectionObject, let seed = sourcePoint(at: location, in: object, mustBeVisible: true)
            else { return }
            selectWithWand(seed: seed, object: object)
            return
        }
        guard cropLayerID == nil, rasterSelectionTool == nil, !pathMode.drawsFreehand, pathMode != .knife, pathMode != .warp else { return }
        if pathMode == .eraser {
            guard let artboard, navigationSample == nil else { return }
            let point = viewport.documentPoint(at: location)
            guard CGRect(origin: .zero, size: artboardSize(artboard)).contains(point) else { return }
            let eraser = VectorEraser(centerline: CGMutablePath(), firstPoint: point, diameter: CGFloat(eraserDiameter))
            submit(.erase(eraser, artboardID: artboard.id, scope: scope))
            return
        }
        if pathMode == .pen {
            guard navigationSample == nil, let artboard else { return }
            let point = viewport.documentPoint(at: location)
            guard CGRect(origin: .zero, size: artboardSize(artboard)).contains(point) else { return }
            finishPenPoint(PathNode(anchor: point))
            return
        }
        if pathMode == .nodes, let artboard,
           let handles = nodeHandles(in: LayerHierarchy(artboard.objects).rows()) {
            let point = viewport.documentPoint(at: location)
            if let target = handles.target(at: point, scale: viewport.scale, anchorsOnly: true) {
                pickNode?(target.index)
                return
            }
        }
        if guideHandles?.marker(at: location) != nil { return }
        if shapeTarget(at: location) == nil && gradientTarget(at: location) == nil
            && rasterMaskTarget(at: location) == nil {
            select?(hitTestObject(at: location)?.id)
        }
    }

    @objc private func resizeShape(_ gesture: ResizeGesture) {
        switch gesture.state {
        case .began:
            guard canEdit, pendingGestureID == nil, navigationSample == nil else { return }
            if case .marquee? = drag { finishDrag() }
            guard drag == nil else { return }
            if let (handles, handle) = resizeTarget(at: gesture.start) {
                drag = .transform(handles, handle)
                updateDrag(delta: gesture.translation, constrainSize: gesture.constrainSize)
            } else if let radial = radialTarget(at: gesture.start) {
                drag = radial
                let original: CanvasObject
                switch radial {
                case .gradient(let object, _, _):
                    original = object
                    gradientInteraction?(true)
                case .rasterMask(let handles, _, _):
                    original = handles.object
                    maskInteraction?(true)
                default: return
                }
                radialDrag = (original, original, .zero, gesture.constrainSize)
                updateRadialDrag(gesture)
            }
        case .changed, .ended:
            if radialDrag != nil {
                updateRadialDrag(gesture)
                if gesture.state == .ended { finishDrag() }
                return
            }
            guard case .transform(let handles, .resize)? = drag else { return }
            updateDrag(delta: gesture.translation, constrainSize: gesture.constrainSize)
            if gesture.state == .ended {
                if let edited = previews[handles.object.id], edited != handles.object {
                    submit(.transform(edited))
                }
                finishDrag()
            }
        case .cancelled, .failed:
            if radialDrag != nil {
                restoreInspectorPreview()
                finishDrag()
            } else if case .transform(_, .resize)? = drag {
                finishDrag()
            }
        default:
            break
        }
    }

    private func updateRadialDrag(_ gesture: ResizeGesture) {
        guard var current = radialDrag else { return }
        let translation = gesture.translation
        if current.modifiesAspect != gesture.constrainSize {
            radialDrag = (current.latest, current.latest, translation, gesture.constrainSize)
            return
        }
        let delta = CGPoint(x: translation.x - current.origin.x, y: translation.y - current.origin.y)
        var edited = current.base
        if var style = edited.style, case .gradient? = drag {
            let geometry = GradientGeometry(frame: edited.localFrame, value: style.gradient)
            let local = localDelta(delta, for: edited)
            if current.modifiesAspect {
                let radius = geometry.radius * CGFloat(style.gradient.radiusScale ?? 1)
                if delta != .zero {
                    style.gradient.radialAspect = RadialAspect.editing(style.gradient.radialAspect ?? 1,
                                                                      by: local, relativeTo: radius)
                }
            } else if delta != .zero {
                let start = geometry.location(of: .direction, mode: .radial, gradient: style.gradient)
                let end = CGPoint(x: start.x + local.x, y: start.y + local.y)
                style.gradient = geometry.editing(.direction, to: end, mode: .radial, original: style.gradient)
            }
            edited.style = style
        } else if let mask = edited.raster?.layerMask, case .rasterMask? = drag {
            let handles = RasterMaskHandles(object: edited, mask: mask, viewport: viewport)
            if current.modifiesAspect {
                var updated = mask
                let frame = handles.sourceFrame
                let ratio = Double(frame.height / frame.width)
                let radius = CGFloat(mask.position / 100) * frame.height
                if delta != .zero {
                    updated.radialAspect = RadialAspect.editing(mask.radialAspect ?? 1,
                                                               by: localDelta(delta, for: edited),
                                                               relativeTo: radius, circle: ratio)
                }
                edited.raster?.layerMask = updated
            } else {
                edited = handles.editing(.direction, by: delta)
            }
        }
        guard edited != current.latest else { return }
        current.latest = edited
        radialDrag = current
        previewInspector?(edited)
    }

    private func localDelta(_ delta: CGPoint, for object: CanvasObject) -> CGPoint {
        let transform = object.documentTransform
        let origin = transform.tx
        let ordinate = transform.ty
        let world = CGPoint(x: origin + delta.x / viewport.scale, y: ordinate + delta.y / viewport.scale)
        return world.applying(transform.inverted())
    }

    func cancelMaskWork() {
        cancelCorrection()
        wandSession = UUID()
        wandTask?.cancel()
        wandTask = nil
        brushDraft = nil
    }

    private func cancelCorrection() {
        correctionID = UUID()
        correctionTask?.cancel()
        correctionTask = nil
        correcting = nil
        correctionIndicator.stopAnimating()
    }

    private func correctMask(_ object: CanvasObject, stroke: MaskBrushStroke) {
        guard correctionTask == nil, let reference = object.raster, let originalURL else { return }
        let token = UUID()
        correctionID = token
        correcting = object
        if correctionIndicator.superview == nil {
            correctionIndicator.isUserInteractionEnabled = false
            correctionIndicator.accessibilityLabel = "Correcting mask"
            addSubview(correctionIndicator)
        }
        correctionIndicator.center = CGPoint(x: bounds.midX, y: bounds.midY)
        correctionIndicator.startAnimating()
        correctionTask = Task { [weak self] in
            let url = await originalURL(reference)
            let worker = Task.detached(priority: .userInitiated) {
                try ForegroundMask.correct(object, stroke: stroke, url: url)
            }
            let edited = try? await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard let self, self.correctionID == token, !Task.isCancelled else { return }
            self.correctionIndicator.stopAnimating()
            self.correcting = nil
            self.correctionTask = nil
            if let edited, self.artboard?.objects.contains(object) == true, self.selection.contains(object.id) {
                self.finishMaskStroke?(edited)
            }
        }
    }

    private func paintMask(at location: CGPoint, start: Bool, end: Bool) {
        guard correctionTask == nil, let mode = maskBrushMode, canEdit, navigationSample == nil,
              let id = selection.first, let layer = artboard?.objects.first(where: { $0.id == id }),
              let p = sourcePoint(at: location, in: layer, mustBeVisible: start) else { return }
        if start {
            brushDraft = (layer, MaskBrushStroke(mode: mode, size: maskBrushSize, points: [p]))
        } else if brushDraft?.stroke.points.last != p {
            brushDraft?.stroke.points.append(p)
        }
        if end {
            if let draft = brushDraft { correctMask(draft.original, stroke: draft.stroke) }
            brushDraft = nil
        }
        setNeedsDisplay()
    }

    @objc private func dragOne(_ gesture: UIPanGestureRecognizer) {
        let delta = gesture.translation(in: self)
        if maskBrushMode != nil {
            let location = gesture.location(in: self)
            switch gesture.state {
            case .began:
                paintMask(at: singlePanStart ?? location, start: true, end: false)
                singlePanStart = nil
                paintMask(at: location, start: false, end: false)
            case .changed, .ended: paintMask(at: location, start: false, end: gesture.state == .ended)
            default: brushDraft = nil; setNeedsDisplay()
            }
            return
        }
        switch gesture.state {
        case .began:
            guard canEdit, pendingGestureID == nil, navigationSample == nil else { return }
            let location = gesture.location(in: self)
            let start = singlePanStart ?? CGPoint(x: location.x - delta.x, y: location.y - delta.y)
            singlePanStart = nil
            if rasterSelectionTool != nil {
                guard rasterSelectionTool == .lasso, lassoMode != .polygon, let object = rasterSelectionObject,
                      sourcePoint(at: start, in: object, mustBeVisible: true) != nil else { return }
                if lassoMode == .magnetic, let reference = object.raster, let source = images[reference.id],
                   magneticPixels?.source !== source,
                   let pixels = RasterSelectionPixels(image: source, maximumDimension: 512) {
                    magneticPixels = (source, pixels)
                }
                drag = .lasso(object)
                recordLasso(at: start, object: object)
                recordLasso(at: location, object: object)
            } else if cropLayerID != nil {
                guard let artboard,
                      let handles = cropHandles(in: LayerHierarchy(artboard.objects).rows(), usePreview: false),
                      let handle = handles.target(at: start) else { return }
                drag = .crop(handles, handle)
            } else if pathMode == .pen {
                guard let artboard else { return }
                let point = viewport.documentPoint(at: start)
                guard CGRect(origin: .zero, size: artboardSize(artboard)).contains(point) else { return }
                drag = .pen(point)
            } else if pathMode == .knife {
                guard selection.count == 1 else { return }
                drag = .knife(viewport.documentPoint(at: start))
                knifeEnd = viewport.documentPoint(at: location)
                setNeedsDisplay()
            } else if pathMode == .warp {
                guard let artboard,
                      let selected = warpCage(in: LayerHierarchy(artboard.objects).rows()),
                      let corner = selected.cage.target(at: viewport.documentPoint(at: start), scale: viewport.scale)
                else { return }
                drag = .warp(selected.cage, corner, selected.object)
            } else if pathMode.drawsFreehand || pathMode == .eraser {
                guard let artboard else { return }
                let point = viewport.documentPoint(at: start)
                guard CGRect(origin: .zero, size: artboardSize(artboard)).contains(point) else { return }
                drag = pathMode == .eraser ? .erase(CGFloat(eraserDiameter)) : .freehand(drawingStroke)
                freehandStroke.record(point, scale: viewport.scale)
                recordFreehand(at: location)
            } else if pathMode == .nodes {
                guard let artboard,
                      let handles = nodeHandles(in: LayerHierarchy(artboard.objects).rows(), usePreview: false),
                      let target = handles.target(at: viewport.documentPoint(at: start), scale: viewport.scale)
                else { return }
                pickNode?(target.index)
                drag = .node(handles, target)
            } else if let guide = guideHandles?.marker(at: start) {
                drag = .guide(guide)
            } else if let (handles, handle) = shapeTarget(at: start) {
                drag = .transform(handles, handle)
            } else if let (handles, handle, offset) = rasterMaskTarget(at: start) {
                drag = .rasterMask(handles, handle, gripOffset: offset)
                maskInteraction?(true)
            } else if let (object, handle, offset) = gradientTarget(at: start) {
                drag = .gradient(object, handle, gripOffset: offset)
                gradientInteraction?(true)
            } else if selectingMultiple {
                drag = .marquee(start)
            } else if let object = hitTestObject(at: start), let artboard {
                select?(object.id)
                if let movable = artboard.movableObjects(for: object.id), !movable.isEmpty {
                    drag = .objects(movable, focus: object.id)
                    if let aids = artboard.aids, aids.snapping {
                        snapping = CanvasSnap(artboard: artboard, moving: movable, settings: aids)
                    }
                }
            }
            updateDrag(delta: delta)
        case .changed:
            updateSingleDrag(gesture, delta: delta, final: false)
        case .ended:
            updateSingleDrag(gesture, delta: delta, final: true)
            switch drag {
            case .lasso(let object):
                let region = RasterLasso(points: lassoDraft)
                if region.isValid { finishLasso(region, object: object) }
            case .pen:
                if let penPreview { finishPenPoint(penPreview) }
            case .freehand(let stroke):
                if let artboard, var object = freehandStroke.object(at: viewport.scale, stroke: stroke) {
                    if pathMode == .brush { object.layerName = "Brush Stroke" }
                    submit(.addPath(object, artboardID: artboard.id))
                }
            case .knife(let start):
                if let artboard, let id = selection.first, let knifeEnd {
                    submit(.cut(VectorKnife(start: start, end: knifeEnd), artboardID: artboard.id, objectID: id))
                }
            case .warp(_, _, let original):
                if warpPreview != nil, let edited = previews[original.id], edited != original {
                    submit(.warp(original: original, replacement: edited))
                }
            case .erase(let width):
                if let artboard, let first = freehandStroke.points.first {
                    let eraser = VectorEraser(centerline: freehandStroke.preview, firstPoint: first, diameter: width)
                    submit(.erase(eraser, artboardID: artboard.id, scope: scope))
                }
            case .crop(let handles, _):
                let original = handles.object
                if let crop = previews[original.id]?.raster?.crop, crop != original.raster?.crop {
                    submit(.crop(original: original, bounds: crop))
                }
            case .node(let handles, _):
                if let edited = previews[handles.object.id], edited != handles.object {
                    submit(.transform(edited))
                }
            case .objects(let original, let focus):
                let edited = original.compactMap { previews[$0.id] }
                if edited.count == original.count, edited != original {
                    submit(.move(edited, focus: focus))
                }
            case .transform(let handles, _):
                let original = handles.object
                if let edited = previews[original.id], edited != original {
                    submit(.transform(edited))
                }
            case .guide:
                if let artboard, let previewAids, previewAids != artboard.aids {
                    commitGuides(previewAids, on: artboard.id)
                }
            case .marquee:
                if let marquee { selectArea?(objectsInArea(marquee)) }
            default:
                break
            }
            finishDrag()
        case .cancelled, .failed:
            restoreInspectorPreview()
            finishDrag()
        default:
            break
        }
    }

    private func updateSingleDrag(_ gesture: UIPanGestureRecognizer, delta: CGPoint, final: Bool) {
        switch drag {
        case .knife:
            knifeEnd = viewport.documentPoint(at: gesture.location(in: self))
            setNeedsDisplay()
        case .lasso(let object):
            recordLasso(at: gesture.location(in: self), object: object)
        case .freehand, .erase:
            recordFreehand(at: gesture.location(in: self), final: final)
        default:
            updateDrag(delta: delta)
        }
    }

    @objc private func markByHolding(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: self)
        switch gesture.state {
        case .began:
            guard canEdit, canHoldMarquee, pendingGestureID == nil, navigationSample == nil,
                  !resizeGesture.hasHandle, drag == nil else { return }
            drag = .marquee(holdStart ?? location)
            setNeedsDisplay()
        case .changed, .ended:
            guard case .marquee(let origin)? = drag else { return }
            let delta = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
            updateDrag(delta: delta)
            if gesture.state == .ended {
                if let marquee, max(marquee.width, marquee.height) >= 5 {
                    selectArea?(objectsInArea(marquee))
                }
                finishDrag()
            }
        case .cancelled, .failed:
            if case .marquee? = drag { finishDrag() }
        default:
            break
        }
    }

    private var canHoldMarquee: Bool {
        maskBrushMode == nil && cropLayerID == nil && rasterSelectionTool == nil && pathMode == .select && !selectingMultiple
    }

    private var rasterSelectionObject: CanvasObject? {
        guard let id = rasterSelectionLayerID, let artboard else { return nil }
        return artboard.objects.first { $0.id == id && $0.raster != nil }
    }

    private func sourcePoint(at location: CGPoint, in object: CanvasObject,
                             mustBeVisible: Bool = false) -> PathPoint? {
        guard let raster = object.raster else { return nil }
        let local = viewport.documentPoint(at: location).applying(object.documentTransform.inverted())
        if mustBeVisible && !object.localFrame.contains(local) { return nil }
        let source = raster.sourceFrame(in: object.localFrame)
        let x = min(1, max(0, (local.x - source.minX) / source.width))
        let y = min(1, max(0, (local.y - source.minY) / source.height))
        return PathPoint(CGPoint(x: x, y: y))
    }

    private func placeLassoVertex(at location: CGPoint, close: Bool = false) {
        guard let object = rasterSelectionObject, let raster = object.raster,
              let point = sourcePoint(at: location, in: object, mustBeVisible: lassoDraft.isEmpty) else { return }
        let source = raster.sourceFrame(in: object.localFrame)
        let width = Double(source.width * viewport.scale)
        let height = Double(source.height * viewport.scale)
        if let first = lassoDraft.first, lassoDraft.count > 2 {
            let distance = hypot((point.x - first.x) * width, (point.y - first.y) * height)
            if distance <= 14 {
                completePolygonLasso(object)
                return
            }
        }
        let crop = raster.crop
        let x = min(1 - crop.right, max(crop.left, point.x))
        let y = min(1 - crop.bottom, max(crop.top, point.y))
        appendLasso(PathPoint(CGPoint(x: CGFloat(x), y: CGFloat(y))), width: width, height: height)
        if close { completePolygonLasso(object) }
        setNeedsDisplay()
    }

    private func completePolygonLasso(_ object: CanvasObject) {
        let region = RasterLasso(points: lassoDraft)
        guard region.isValid else { return }
        lassoDraft.removeAll()
        finishLasso(region, object: object)
        setNeedsDisplay()
    }

    private func recordLasso(at location: CGPoint, object: CanvasObject) {
        guard let raster = object.raster, let point = sourcePoint(at: location, in: object) else { return }
        let source = raster.sourceFrame(in: object.localFrame)
        let width = Double(source.width * viewport.scale)
        let height = Double(source.height * viewport.scale)
        let previous = lastLassoTouch ?? point
        lastLassoTouch = point
        if lassoMode == .magnetic, let pixels = magneticPixels?.pixels {
            let dx = point.x - previous.x
            let dy = point.y - previous.y
            let distance = hypot(dx * width, dy * height)
            let steps = max(1, min(32, Int(ceil(distance / 5))))
            for step in 1...steps {
                let fraction = Double(step) / Double(steps)
                let x = previous.x + dx * fraction
                let y = previous.y + dy * fraction
                let candidate = PathPoint(CGPoint(x: CGFloat(x), y: CGFloat(y)))
                let snapped = pixels.snap(candidate, radiusX: 16 / width, radiusY: 16 / height)
                let bounded = PathPoint(CGPoint(x: CGFloat(min(1 - raster.crop.right, max(raster.crop.left, snapped.x))),
                                               y: CGFloat(min(1 - raster.crop.bottom, max(raster.crop.top, snapped.y)))))
                appendLasso(bounded, width: width, height: height)
            }
        } else {
            appendLasso(point, width: width, height: height)
        }
        setNeedsDisplay()
    }

    private func appendLasso(_ point: PathPoint, width: Double, height: Double) {
        guard lassoDraft.count < RasterLasso.maximumPoints else { return }
        if let previous = lassoDraft.last {
            let dx = (point.x - previous.x) * width
            let dy = (point.y - previous.y) * height
            if hypot(dx, dy) < 2 { return }
        }
        lassoDraft.append(point)
    }

    private func finishLasso(_ lasso: RasterLasso, object: CanvasObject) {
        let selection: RasterSelectionRegion?
        if rasterSelectionMode == .replace {
            selection = .lasso(lasso)
        } else {
            let frame: (width: Int, height: Int)
            if case .wand(let existing) = selectionAccumulator {
                frame = (existing.width, existing.height)
            } else if let raster = object.raster, let source = images[raster.id] {
                frame = (source.width, source.height)
            } else if let raster = object.raster {
                let fraction = min(1.0, Double(RasterWandRegion.maximumDimension) / Double(max(raster.width, raster.height)))
                frame = (max(1, Int((Double(raster.width) * fraction).rounded())),
                         max(1, Int((Double(raster.height) * fraction).rounded())))
            } else {
                return
            }
            guard let region = RasterWandRegion.rasterizing(lasso, width: frame.width, height: frame.height) else {
                return
            }
            selection = RasterSelectionRegion.applying(region, to: selectionAccumulator, mode: rasterSelectionMode)
        }
        selectionAccumulator = selection
        rasterSelection = selection
        showRasterSelection?(object.id, .lasso, selection)
    }

    private func selectWithWand(seed: PathPoint, object: CanvasObject) {
        guard let reference = object.raster, let image = images[reference.id] else { return }
        let mode = rasterSelectionMode
        let session = wandSession
        let request = UUID()
        let previous = wandTask
        lastWandRequest = request
        wandPending?(object.id, true)
        wandTask = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled, let self, self.wandSession == session else { return }
            let existing = self.selectionAccumulator
            let worker = Task.detached(priority: .userInitiated) { () -> RasterSelectionRegion? in
                let source = (try? RasterAdjustmentRenderer.render(image, reference: reference)) ?? image
                guard !Task.isCancelled, let pixels = RasterSelectionPixels(image: source),
                      let region = pixels.flood(from: seed, tolerance: 32, crop: reference.crop) else { return existing }
                return RasterSelectionRegion.applying(region, to: existing, mode: mode)
            }
            let region = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, self.wandSession == session else { return }
            self.selectionAccumulator = region
            self.showRasterSelection?(object.id, .wand, region)
            if self.lastWandRequest == request {
                self.wandTask = nil
                self.wandPending?(object.id, false)
            }
        }
    }

    private func drawRasterSelection(in context: CGContext) {
        guard let object = rasterSelectionObject, let raster = object.raster else {
            selectionOutline.update(nil, crop: nil)
            return
        }
        let source = raster.sourceFrame(in: object.localFrame)
        if !lassoDraft.isEmpty {
            drawLassoDraft(in: context, object: object, source: source)
            if rasterSelectionMode == .replace {
                selectionOutline.update(nil, crop: nil)
                return
            }
        }
        func screen(_ point: CGPoint) -> CGPoint {
            viewport.viewPoint(at: point.applying(object.documentTransform))
        }
        let upperLeft = screen(source.origin)
        let upperRight = screen(CGPoint(x: source.maxX, y: source.minY))
        let lowerLeft = screen(CGPoint(x: source.minX, y: source.maxY))
        var transform = CGAffineTransform(
            a: upperRight.x - upperLeft.x, b: upperRight.y - upperLeft.y,
            c: lowerLeft.x - upperLeft.x, d: lowerLeft.y - upperLeft.y,
            tx: upperLeft.x, ty: upperLeft.y
        )
        let normalized = selectionOutline.boundary(for: rasterSelection)
        let path = normalized?.moving.copy(using: &transform)
        let small = normalized?.small?.copy(using: &transform)
        let clip = CGMutablePath()
        let frame = object.localFrame
        clip.move(to: screen(frame.origin))
        clip.addLine(to: screen(CGPoint(x: frame.maxX, y: frame.minY)))
        clip.addLine(to: screen(CGPoint(x: frame.maxX, y: frame.maxY)))
        clip.addLine(to: screen(CGPoint(x: frame.minX, y: frame.maxY)))
        clip.closeSubpath()
        selectionOutline.update(path, small: small, crop: clip)
    }

    private func drawLassoDraft(in context: CGContext, object: CanvasObject, source: CGRect) {
        let path = RasterLasso(points: lassoDraft).path(in: source, closed: false)
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(object.documentTransform)
        context.clip(to: object.localFrame)
        context.setLineWidth(2 / viewport.scale)
        context.setStrokeColor(UIColor.black.cgColor)
        context.addPath(path)
        context.strokePath()
        context.setLineWidth(1.5 / viewport.scale)
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineDash(phase: 0, lengths: [4 / viewport.scale, 4 / viewport.scale])
        context.addPath(path)
        context.strokePath()
        if lassoMode == .polygon, let first = lassoDraft.first {
            let center = CGPoint(x: source.minX + CGFloat(first.x) * source.width,
                                 y: source.minY + CGFloat(first.y) * source.height)
            let radius = 4 / viewport.scale
            context.setLineDash(phase: 0, lengths: [])
            context.setFillColor(UIColor.white.cgColor)
            context.setStrokeColor(UIColor.black.cgColor)
            let handle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.fillEllipse(in: handle)
            context.strokeEllipse(in: handle)
        }
    }

    private func recordFreehand(at location: CGPoint, final: Bool = false) {
        let point = viewport.documentPoint(at: location)
        freehandStroke.record(point, scale: viewport.scale, final: final)
        setNeedsDisplay()
    }

    private func submit(_ edit: CanvasGestureEdit) {
        guard let commitGesture else { return }
        let token = UUID()
        pendingGestureID = token
        commitGesture(edit) { [weak self] saved in
            guard let self, self.pendingGestureID == token else { return }
            if saved {
                self.clearCommittedPreview()
            } else {
                self.pendingGestureID = nil
                self.finishDrag()
            }
        }
    }

    private func updateDrag(delta: CGPoint, constrainSize: Bool = false) {
        switch drag {
        case .pen(let anchor):
            penPreview = PathNode(anchor: anchor,
                                  tangent: CGPoint(x: delta.x / viewport.scale, y: delta.y / viewport.scale))
        case .node(let handles, let target):
            let move = CGPoint(x: delta.x / viewport.scale, y: delta.y / viewport.scale)
            if let edited = handles.moving(target, by: move) { previews = [edited.id: edited] }
            else { previews.removeAll() }
        case .warp(let cage, let corner, let original):
            let move = CGPoint(x: delta.x / viewport.scale, y: delta.y / viewport.scale)
            if hypot(move.x, move.y) < 0.000001 {
                warpPreview = nil
                previews.removeValue(forKey: original.id)
            } else if let changed = cage.moving(corner, by: move), let object = changed.object() {
                warpPreview = changed
                previews = [object.id: object]
            }
        case .objects(let original, _):
            let rawMove = CGPoint(x: delta.x / viewport.scale, y: delta.y / viewport.scale)
            let snapped = snapping?.placement(for: rawMove, atScale: viewport.scale, retaining: snapResult)
            let move = snapped?.move ?? rawMove
            let translated = original.map { object in
                var changed = object
                changed.x += Double(move.x)
                changed.y += Double(move.y)
                return changed
            }
            if translated.allSatisfy(\.isValid) {
                previews = Dictionary(uniqueKeysWithValues: translated.map { ($0.id, $0) })
                snapResult = snapped
            }
        case .crop(let handles, let handle):
            let original = handles.object
            if let crop = handles.crop(moving: handle, by: delta),
               let changed = original.cropped(to: crop), changed != original {
                previews = [changed.id: changed]
            } else {
                previews.removeValue(forKey: original.id)
            }
        case .transform(let handles, let handle):
            let changed = handles.editing(handle, by: delta, constrainSize: constrainSize)
            if case .resize = handle, let artboard, artboard.aids?.snapToArtboard == true {
                let resized = ShapeHandles(object: changed, viewport: viewport)
                let snapped = resized.snappingResize(handle, to: artboardSize(artboard),
                                                     constrainSize: constrainSize, retaining: snapResult)
                previews = [changed.id: snapped.object]
                snapResult = snapped.snap
            } else {
                previews = [changed.id: changed]
                snapResult = nil
            }
        case .gradient(let object, let handle, _):
            guard var style = object.style else { return }
            let geometry = GradientGeometry(frame: object.localFrame, value: style.gradient)
            let transform = object.documentTransform
            let origin = viewport.viewPoint(at: CGPoint.zero.applying(transform))
            let world = viewport.documentPoint(at: CGPoint(x: origin.x + delta.x, y: origin.y + delta.y))
            let localDelta = world.applying(transform.inverted())
            let start = handle == .center ? geometry.center :
                geometry.location(of: handle, mode: style.fill, gradient: style.gradient)
            style.gradient = geometry.editing(handle, to: CGPoint(x: start.x + localDelta.x, y: start.y + localDelta.y),
                                              mode: style.fill, original: style.gradient)
            var updated = object
            updated.style = style
            previewInspector?(updated)
        case .rasterMask(let handles, let handle, _):
            previewInspector?(handles.editing(handle, by: delta))
        case .guide(let guide):
            guard let guideHandles else { return }
            var aids = guideHandles.aids
            guard let index = aids.guides.firstIndex(where: { $0.id == guide.id }) else { return }
            aids.guides[index] = guideHandles.moved(guide, by: delta)
            previewAids = aids
        case .marquee(let start):
            marquee = CGRect(x: min(start.x, start.x + delta.x), y: min(start.y, start.y + delta.y),
                             width: abs(delta.x), height: abs(delta.y))
        case .freehand, .erase, .knife, .lasso, nil:
            return
        }
        setNeedsDisplay()
    }

    private func restoreInspectorPreview() {
        if case .gradient(let original, _, _)? = drag { previewInspector?(original) }
        if case .rasterMask(let handles, _, _)? = drag { previewInspector?(handles.object) }
    }

    private func finishDrag() {
        if case .gradient? = drag { gradientInteraction?(false) }
        if case .rasterMask? = drag { maskInteraction?(false) }
        drag = nil
        radialDrag = nil
        lassoDraft.removeAll()
        lastLassoTouch = nil
        knifeEnd = nil
        penPreview = nil
        freehandStroke = PencilStroke()
        if pendingGestureID == nil {
            warpPreview = nil
            previews.removeAll()
            previewAids = nil
        }
        marquee = nil
        snapping = nil
        snapResult = nil
        setNeedsDisplay()
    }

    private func clearCommittedPreview() {
        guard pendingGestureID != nil, let artboard else { return }
        if let cage = warpPreview {
            // Keep the frame and contour together until the canvas has the saved object.
            guard let object = previews.values.first, artboard.objects.contains(object) else { return }
            if pathMode == .warp, selection.contains(object.id) { savedWarp = (object, cage) }
            warpPreview = nil
        } else if let previewAids {
            guard artboard.aids == previewAids else { return }
        } else {
            let committed = artboard.objects.filter { previews[$0.id] != nil }
            guard committed.count == previews.count, committed.allSatisfy({ object in
                guard let preview = previews[object.id] else { return false }
                return object.x == preview.x && object.y == preview.y && object.width == preview.width
                    && object.height == preview.height && object.rotation == preview.rotation
                    && object.cornerRadii == preview.cornerRadii
                    && object.uniformCornerRadius == preview.uniformCornerRadius
                    && object.polygon == preview.polygon
                    && object.vectorPath == preview.vectorPath
                    && object.raster?.crop == preview.raster?.crop
            }) else { return }
        }
        pendingGestureID = nil
        previews.removeAll()
        previewAids = nil
        setNeedsDisplay()
    }

    @objc private func navigateCanvas(_ gesture: UIGestureRecognizer) {
        guard !resizeGesture.hasHandle, gesture.state == .began || gesture.state == .changed,
              gesture.numberOfTouches == 2 else {
            navigationSample = nil
            return
        }
        let current = CanvasNavigationSample(first: gesture.location(ofTouch: 0, in: self),
                                             second: gesture.location(ofTouch: 1, in: self))
        let previous = navigationSample
        navigationSample = current
        if brushDraft != nil { brushDraft = nil; setNeedsDisplay() }

        if drag != nil {
            restoreInspectorPreview()
            finishDrag()
        }
        guard let previous, current != previous else { return }
        viewport.navigate(from: previous, to: current)
        constrainViewport()
        fitting = false
        setNeedsDisplay()
    }

    private func constrainViewport() {
        guard let artboard else { return }
        viewport.constrain(artboard: artboardSize(artboard), in: bounds.size)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === holdMarquee {
            guard canEdit, canHoldMarquee, pendingGestureID == nil else { return false }
            let point = touch.location(in: self)
            guard shapeTarget(at: point) == nil, gradientTarget(at: point) == nil, rasterMaskTarget(at: point) == nil,
                  guideHandles?.marker(at: point) == nil, hitTestObject(at: point) == nil else { return false }
            holdStart = point
            return true
        }
        if gestureRecognizer === resizeGesture {
            guard maskBrushMode == nil, canEdit, pendingGestureID == nil, navigationSample == nil, pathMode == .select,
                  !selectingMultiple, selection.count == 1 else { return false }
            if drag == nil || resizeGesture.hasHandle { return true }
            if case .marquee? = drag { return true }
            return false
        }
        if gestureRecognizer === singlePan {
            guard rasterSelectionTool != .wand, rasterSelectionTool != .lasso || lassoMode != .polygon else { return false }
            let point = touch.location(in: self)
            if maskBrushMode != nil { singlePanStart = point; return true }
            if cropLayerID != nil {
                guard let artboard, let handles = cropHandles(in: LayerHierarchy(artboard.objects).rows()),
                      handles.target(at: point) != nil else { return false }
            } else if resizeTarget(at: point) != nil || radialTarget(at: point) != nil {
                return false
            }
            singlePanStart = point
        }
        guard gestureRecognizer === doubleTap else { return true }
        guard maskBrushMode == nil, canEdit, pendingGestureID == nil, cropLayerID == nil else { return false }
        if rasterSelectionTool == .lasso && lassoMode == .polygon { return true }
        guard rasterSelectionTool == nil else { return false }
        let location = touch.location(in: self)
        switch pathMode {
        case .select:
            return guideHandles?.target(at: location) != nil
                || artboard.map { textFrame(at: location, on: $0) != nil } == true
        case .nodes:
            return artboard.flatMap { insertionHandles(at: location, artboard: $0) } != nil
        case .pen, .pencil, .brush, .eraser, .knife, .warp:
            return false
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard super.gestureRecognizerShouldBegin(gestureRecognizer) else { return false }
        if gestureRecognizer === resizeGesture { return navigationSample == nil }
        if gestureRecognizer === twoPan || gestureRecognizer === pinch || gestureRecognizer === singlePan {
            return !resizeGesture.hasHandle
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === resizeGesture || otherGestureRecognizer === resizeGesture {
            return true
        }
        let thisNavigates = gestureRecognizer === pinch || gestureRecognizer === twoPan
        let otherNavigates = otherGestureRecognizer === pinch || otherGestureRecognizer === twoPan
        let thisEdits = gestureRecognizer === singlePan || gestureRecognizer === holdMarquee
        let otherEdits = otherGestureRecognizer === singlePan || otherGestureRecognizer === holdMarquee
        return (thisNavigates && (otherNavigates || otherEdits)) || (otherNavigates && thisEdits)
    }
}

extension CanvasSurface {
    static func checkWarpPreviewHandoff() -> ProbeResult {
        let name = "Warp preview during save"
        let original = CanvasObject(kind: .rectangle, x: 30, y: 30, width: 100, height: 100)
        guard let initial = PathWarp(object: original),
              let moved = initial.moving(1, by: CGPoint(x: 30, y: 15)),
              let replacement = moved.object() else {
            return ProbeResult(name, false, "Could not create the warped preview.")
        }

        let canvas = CanvasSurface()
        var board = Artboard(id: UUID(), width: 300, height: 300, objects: [original])
        canvas.artboard = board
        canvas.pathMode = .warp
        canvas.selection = [original.id]
        canvas.warpPreview = moved
        canvas.previews = [replacement.id: replacement]
        canvas.pendingGestureID = UUID()

        canvas.finishDrag()
        canvas.clearCommittedPreview()
        let held = canvas.warpPreview?.documentCorners == moved.documentCorners
            && canvas.previews[replacement.id] == replacement
            && canvas.pendingGestureID != nil

        board.objects = [replacement]
        canvas.artboard = board
        canvas.clearCommittedPreview()
        let promoted = canvas.savedWarp?.cage.documentCorners == moved.documentCorners
            && canvas.savedWarp?.object == replacement
            && canvas.warpPreview == nil && canvas.previews.isEmpty && canvas.pendingGestureID == nil
        return ProbeResult(name, held && promoted,
                           "Kept both previews while the original was displayed: \(held). Adopted the saved frame and contour together: \(promoted).")
    }
}
