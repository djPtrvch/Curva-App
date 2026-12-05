import Foundation
import SwiftUI

enum CanvasEdit {
    case add(ShapeKind)
    case addTextFromShape(UUID)
    case trace(source: CanvasObject, fills: [TraceFill])
    case replace(CanvasObject)
    case rasterSelection(RasterSelectionOperation, RasterSelectionSnapshot)
    case pasteRasterSelection
    case duplicate
    case delete
    case deleteLayers(Set<UUID>)
    case moveLayer(Int)
    case group(Set<UUID>)
    case outlineStroke
    case boolean(BooleanOperation, Set<UUID>, onSaved: () -> Void)
    case canvasAids(ArtboardAids)
    case align(Set<UUID>, CanvasAlignment, AlignmentReference, UUID?)
    case move(UUID, LayerPlacement, artboardID: UUID)
    case layerVisibility(UUID)
    case layerLock(UUID)
    case renameLayer(UUID, String)
    case revealAll
    case unlockAll
    case ungroup
    case flip(horizontal: Bool)
    case toggleLock
    case toggleHidden
}

struct EditorWorkspace<BackButton: View, Header: View>: View {
    let artboard: Artboard
    let selection: UUID?
    let images: [UUID: CGImage]
    let originalURL: (RasterReference) async -> URL
    let zoom: CanvasZoom
    let busy: Bool
    let backButton: BackButton
    let header: (Bool, CGFloat) -> Header
    let select: (UUID?) -> Void
    let edit: (CanvasEdit) -> Void
    let preview: (CanvasObject) -> Void
    let interaction: (InspectorInteraction, Bool) -> Void
    @Binding var pathMode: PathEditMode
    @Binding var penDraft: PenDraft
    @Binding var rasterSelectionRestoration: RasterSelectionRestoration?
    let canPasteRasterSelection: Bool
    let commitGesture: CanvasGestureHandler
    private enum Panel: String { case layers = "Layers", inspector = "Inspector" }
    @State private var panel: Panel?
    @State private var fontPickerLayerID: UUID?
    @State private var cropLayerID: UUID?
    @State private var rasterSelectionLayerID: UUID?
    @State private var rasterSelection: RasterSelectionRegion?
    @State private var rasterSelectionTool: RasterSelectionTool?
    @State private var lassoMode = LassoDrawingMode.freehand
    @State private var rasterSelectionMode = RasterSelectionMode.replace
    @State private var brushMode: MaskBrushMode?
    @State private var maskBrushSize = 48.0
    @State private var wandPending = false
    @State private var selectionReset = UUID()
    @State private var textOutlineMessage: String?
    @State private var collapsedGroups: Set<UUID> = []
    @State private var selectingMultiple = false
    @State private var selectedNodeIndex: Int?
    @State private var showingBrushProfiles = false
    @State private var adjustingStrokeWidth = false
    @State private var eraserDiameter = 120.0
    @State private var brushStroke = ShapeStroke(color: .graphite, width: 24, profile: .tapered)
    @State private var pencilStyle = ShapeStroke(color: .blue, width: 8)
    @State private var marked: Set<UUID> = []
    @State private var groupScope: UUID?
    @State private var alignmentReference = AlignmentReference.selection
    @State private var keyObject: UUID?

    private var hierarchy: LayerHierarchy { LayerHierarchy(artboard.objects) }

    private var selected: CanvasObject? {
        guard selection != groupScope else { return nil }
        return selection.flatMap { hierarchy.byID[$0] }
    }

    private var canWarpSelection: Bool {
        guard !selectingMultiple, let object = selected,
              !object.hidden, !hierarchy.isLocked(object.id) else { return false }
        switch object.kind {
        case .rectangle, .roundedRectangle, .ellipse, .polygon, .line, .path: return true
        case .image, .group, .text: return false
        }
    }

    private var activeCropLayer: UUID? {
        guard pathMode == .select, !selectingMultiple, let cropLayerID,
              let selected, selected.id == cropLayerID, selected.raster != nil,
              let row = hierarchy.rows().first(where: { $0.id == cropLayerID }),
              !row.hidden, !row.locked else { return nil }
        return cropLayerID
    }

    private var activeRasterSelectionLayer: UUID? {
        guard pathMode == .select, !selectingMultiple, cropLayerID == nil,
              let id = rasterSelectionLayerID, selected?.id == id, selected?.raster != nil,
              let row = hierarchy.rows().first(where: { $0.id == id }),
              !row.hidden, !row.locked else { return nil }
        return id
    }

    private var editingGradient: Bool {
        guard pathMode == .select, !selectingMultiple else { return false }
        let fill = selected?.style?.fill
        return fill == .linear || fill == .radial
    }

    private static var toolRailWidth: CGFloat { 62 }

    var body: some View {
        GeometryReader { geometry in
            let panelWidth = min(264, geometry.size.width * 0.72)
            let panelBesideHeader = geometry.size.width >= 960
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    toolRail
                    VStack(spacing: 0) {
                        header(panelBesideHeader, Self.toolRailWidth)
                        canvasArea
                            .overlay(alignment: .trailing) {
                                if !panelBesideHeader, let panel {
                                    detailPanel(panel).frame(width: panelWidth)
                                }
                            }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .trailing) {
                        if panelBesideHeader, let panel {
                            detailPanel(panel).frame(width: panelWidth)
                        }
                    }
                }
                Divider()
                footer(panelWidth: panelWidth)
                    .padding(.bottom, -6)
            }
        }
        .onChange(of: artboard.id) { _, _ in
            cancelRasterSelection()
            fontPickerLayerID = nil
            setPathMode(.select)
        }
        .onChange(of: panel) { _, _ in fontPickerLayerID = nil }
        .onChange(of: selectingMultiple) { _, _ in
            cropLayerID = nil
            fontPickerLayerID = nil
        }
        .onChange(of: pathMode) { _, mode in
            if mode != .select { cropLayerID = nil }
        }
        .onChange(of: activeRasterSelectionLayer) { _, _ in
            if activeRasterSelectionLayer == nil { cancelRasterSelection() }
        }
        .onChange(of: rasterSelectionRestoration, initial: true) { _, event in
            guard let event else { return }
            rasterSelectionRestoration = nil
            cancelRasterSelection()
            guard let snapshot = event.selection, snapshot.boardID == artboard.id, snapshot.layerID == selection else { return }
            if selectingMultiple { toggleMultipleSelection() }
            cropLayerID = nil
            setPathMode(.select)
            rasterSelectionLayerID = snapshot.layerID
            rasterSelectionTool = snapshot.tool
            lassoMode = snapshot.lassoMode
            rasterSelection = snapshot.region
        }
        .onChange(of: activeCropLayer) { _, id in
            if id == nil, pathMode == .select { cropLayerID = nil }
        }
        .onChange(of: selected?.raster?.layerMask?.shape) { _, _ in brushMode = nil }
        .onChange(of: canEditSelectedRaster) { _, editable in if !editable { brushMode = nil } }
        .onChange(of: selected?.id) { _, _ in
            cropLayerID = nil
            fontPickerLayerID = nil
            textOutlineMessage = nil
        }
        .onChange(of: selected?.text) { _, _ in textOutlineMessage = nil }
        .onChange(of: artboard.objects.map(\.id)) { _, ids in
            marked.formIntersection(ids)
            if let groupScope, !ids.contains(groupScope) { self.groupScope = nil }
        }
        .onChange(of: selection) { _, id in
            brushMode = nil
            selectedNodeIndex = nil
            if !selectingMultiple, let id, id != groupScope, let layer = hierarchy.byID[id] {
                groupScope = layer.parentID
            }
        }
        .onChange(of: selected?.vectorPath?.nodeCount) { _, _ in
            selectedNodeIndex = nil
        }
        .onChange(of: selected?.parentID) { _, id in
            if !selectingMultiple, selected != nil { groupScope = id }
        }
    }

    private var toolRail: some View {
        VStack(spacing: 0) {
            backButton.frame(maxWidth: .infinity, minHeight: 50)
            GeometryReader { area in
                let count = pathMode == .brush ? 14 : 13
                // Three dividers, four points of inset at each end.
                let available = max(1, area.size.height - 11)
                let gap = max(0, min(4, (available - CGFloat(count) * 44) / CGFloat(count + 2)))
                let row = min(46, (available - CGFloat(count + 2) * gap) / CGFloat(count))
                let scale = min(1, row / 36)
                tools(gap: gap)
                    .environment(\.railRowHeight, max(36, row))
                    .scaleEffect(scale, anchor: .top)
                    .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .frame(width: Self.toolRailWidth)
        .frame(maxHeight: .infinity)
        .background {
            Color(uiColor: .secondarySystemGroupedBackground).ignoresSafeArea(edges: .top)
        }
    }

    private var canvasArea: some View {
        EditorCanvas(
            artboard: artboard, selection: highlighted,
            scope: groupScope, selectingMultiple: selectingMultiple,
            editingGradient: editingGradient,
            gradientInteraction: { interaction(.gradientHandle, $0) },
            maskInteraction: { interaction(.rasterMaskHandle, $0) }, previewInspector: preview,
            images: images, zoom: zoom, canEdit: !busy,
            select: tapObject, selectArea: selectMarquee,
            pathMode: pathMode, drawingStroke: pathMode == .brush ? brushStroke : pencilStyle,
            eraserDiameter: eraserDiameter, showStrokeWidthPreview: adjustingStrokeWidth, penNodes: penDraft.nodes,
            appendPenNode: { penDraft.append($0) }, closePen: { finishPen(closed: true) },
            selectedNodeIndex: selectedNodeIndex, pickNode: { selectedNodeIndex = $0 },
            commitGesture: commitGesture, cropLayerID: activeCropLayer,
            rasterSelectionLayerID: activeRasterSelectionLayer,
            rasterSelectionTool: activeRasterSelectionLayer == nil ? nil : rasterSelectionTool,
            rasterSelection: rasterSelection, lassoMode: lassoMode, rasterSelectionMode: rasterSelectionMode,
            selectionReset: selectionReset,
            originalURL: originalURL,
            maskBrushMode: canEditSelectedRaster && selected?.raster?.layerMask?.shape == .foreground
                && selected?.raster?.layerMask?.bypassed == false ? brushMode : nil,
            maskBrushSize: maskBrushSize,
            finishMaskStroke: { edit(.replace($0)) },
            wandPending: { layerID, pending in
                if activeRasterSelectionLayer == layerID { wandPending = pending }
            },
            showRasterSelection: { layerID, tool, region in
                if activeRasterSelectionLayer == layerID, rasterSelectionTool == tool {
                    rasterSelection = region
                    if region == nil, rasterSelectionMode == .subtract { rasterSelectionMode = .replace }
                }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Group {
                if pathMode == .pen { penCommands }
                else if pathMode == .brush { floatingCommands { DrawingStrokeControls(stroke: $brushStroke, adjusting: $adjustingStrokeWidth) } }
                else if pathMode == .pencil { floatingCommands { DrawingStrokeControls(stroke: $pencilStyle, adjusting: $adjustingStrokeWidth) } }
                else if pathMode == .eraser {
                    floatingCommands {
                        StrokeWidthSlider(width: $eraserDiameter, adjusting: $adjustingStrokeWidth, title: "Eraser Diameter")
                    }
                }
                else if pathMode == .nodes { nodeCommands }
                else if activeCropLayer != nil { cropCommands }
                else if activeRasterSelectionLayer != nil { rasterSelectionCommands }
                else if pathMode == .select { selectionMenu }
            }
            .padding(.horizontal, 8)
            .padding(.trailing, Self.toolRailWidth)
            .padding(.bottom, 18)
        }
    }

    private func tools(gap: CGFloat) -> some View {
        VStack(spacing: gap) {
            toolButton("Select", caption: "Select", symbol: "cursorarrow",
                       active: pathMode == .select && !selectingMultiple
                           && activeRasterSelectionLayer == nil) {
                cancelRasterSelection()
                if selectingMultiple { toggleMultipleSelection() }
                setPathMode(.select)
            }
            toolButton("Select Multiple", caption: "Multi", symbol: "checkmark.circle", active: selectingMultiple) {
                if !selectingMultiple { toggleMultipleSelection() }
                setPathMode(.select)
            }
            rasterToolButton(.lasso, caption: "Lasso", symbol: "lasso")
            rasterToolButton(.wand, caption: "Wand", symbol: "wand.and.stars")
            Divider().frame(height: 1).padding(.horizontal, 9)
            toolButton("Pen", caption: "Pen", active: pathMode == .pen, icon: {
                PenNibIcon()
            }) {
                setPathMode(pathMode == .pen ? .select : .pen)
            }
            .disabled(hierarchy.isLocked(artboard.insertionParent(for: selection)))
            toolButton("Pencil", caption: "Pencil", symbol: EditorSymbols.pencil, active: pathMode == .pencil) {
                setPathMode(pathMode == .pencil ? .select : .pencil)
            }
            .disabled(hierarchy.isLocked(artboard.insertionParent(for: selection)))
            toolButton("Vector Brush", caption: "Brush", symbol: EditorSymbols.brush, active: pathMode == .brush) {
                setPathMode(pathMode == .brush ? .select : .brush)
            }
            .disabled(hierarchy.isLocked(artboard.insertionParent(for: selection)))
            if pathMode == .brush { brushProfileMenu }
            toolButton("Vector Eraser", caption: "Eraser", symbol: EditorSymbols.eraser, active: pathMode == .eraser) {
                setPathMode(pathMode == .eraser ? .select : .eraser)
            }
            toolButton("Knife", caption: "Knife", symbol: EditorSymbols.knife, active: pathMode == .knife) {
                setPathMode(pathMode == .knife ? .select : .knife)
            }
            .disabled(pathMode != .knife && (selectingMultiple || selected == nil || selected?.kind == .image
                || selected?.kind == .text || selected?.kind == .group || hierarchy.isLocked(selection)))
            toolButton("Warp", caption: "Warp", symbol: EditorSymbols.warp, active: pathMode == .warp) {
                setPathMode(pathMode == .warp ? .select : .warp)
            }
            .disabled(pathMode != .warp && !canWarpSelection)
            toolButton("Node Tool", caption: "Nodes", symbol: EditorSymbols.nodes, active: pathMode == .nodes) {
                setPathMode(pathMode == .nodes ? .select : .nodes)
            }
            Divider().frame(height: 1).padding(.horizontal, 9)
            Menu {
                ForEach(ShapeKind.allCases.filter { $0 != .image && $0 != .text && $0 != .group && $0 != .path }) { shape in
                    Button(shape.rawValue, systemImage: shape.symbol) { insert(shape) }
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "square.on.circle").font(.system(size: 18, weight: .medium))
                    Text("Shapes").font(.caption2)
                }
                .modifier(RailRow())
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("Shapes")
            .disabled(busy || hierarchy.isLocked(artboard.insertionParent(for: selection)))
            Divider().frame(height: 1).padding(.horizontal, 9)
            toolButton("Add Text", caption: "Text", symbol: "textformat", active: false) { insert(.text) }
                .disabled(hierarchy.isLocked(artboard.insertionParent(for: selection)))
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .tint(.white)
    }

    private var brushProfileMenu: some View {
        let profile = brushStroke.profile ?? .uniform
        return Button {
            showingBrushProfiles.toggle()
        } label: {
            BrushProfileThumbnail(profile: profile)
                .frame(width: 42, height: 34)
                .modifier(RailRow())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Brush Type")
        .accessibilityValue(Text(profile.rawValue))
        .help("Brush Type")
        .disabled(busy)
        .popover(isPresented: $showingBrushProfiles) {
            BrushProfilePicker(selected: profile) { selected in
                brushStroke.profile = selected
                showingBrushProfiles = false
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private func toolButton(
        _ title: String, caption: String, symbol: String, active: Bool, action: @escaping () -> Void
    ) -> some View {
        toolButton(title, caption: caption, active: active, icon: {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
        }, action: action)
    }

    private func toolButton<Icon: View>(
        _ title: String, caption: String, active: Bool, @ViewBuilder icon: () -> Icon, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                icon()
                Text(caption).font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(.primary)
            .modifier(RailRow())
            .background(active ? Color.white.opacity(0.15) : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .disabled(busy)
    }

    private func insert(_ kind: ShapeKind) {
        setPathMode(.select)
        if selectingMultiple { toggleMultipleSelection() }
        edit(.add(kind))
    }

    private func setPathMode(_ mode: PathEditMode) {
        brushMode = nil
        if pathMode != mode {
            penDraft = PenDraft()
            selectedNodeIndex = nil
            showingBrushProfiles = false
            adjustingStrokeWidth = false
        }
        pathMode = mode
        guard mode != .select else { return }
        if selectingMultiple { toggleMultipleSelection() }
    }

    private var penCommands: some View {
        floatingCommands {
            commandButton("Remove Point", symbol: EditorSymbols.removeDraftPoint) { penDraft.undo() }
                .disabled(penDraft.nodes.isEmpty)
            commandButton("Finish Open Path", symbol: EditorSymbols.finishPath) { finishPen(closed: false) }
                .disabled(penDraft.nodes.count < 2)
            commandButton("Close Path", symbol: EditorSymbols.closePath) { finishPen(closed: true) }
                .disabled(penDraft.nodes.count < 3)
        }
    }

    private func finishPen(closed: Bool) {
        guard !busy, let object = VectorPath.object(nodes: penDraft.nodes, closed: closed) else { return }
        commitGesture(.addPath(object, artboardID: artboard.id)) { saved in
            if saved { setPathMode(.select) }
        }
    }

    @ViewBuilder
    private var nodeCommands: some View {
        if let object = selected,
           let row = hierarchy.rows().first(where: { $0.id == object.id }), !row.hidden, !row.locked {
            if let path = object.vectorPath {
                if let index = selectedNodeIndex, let location = path.nodeLocation(index) {
                    floatingCommands {
                        let handles = PathHandles(object: object, path: path)
                        commandButton("Delete Point", symbol: EditorSymbols.deletePoint) {
                            commitNodeEdit(handles.deleting(index: index))
                        }
                        .disabled(!path.canDeleteNode(index))
                        let isSmooth = path.contours[location.contour][location.index].smooth == true
                        let action = isSmooth ? "Make Corner" : "Make Smooth"
                        Button {
                            commitNodeEdit(handles.settingSmooth(!isSmooth, index: index))
                        } label: {
                            if isSmooth { commandIcon(EditorSymbols.nodes) }
                            else { commandIcon { CornerPointIcon() } }
                        }
                        .accessibilityLabel(action)
                        .accessibilityValue(isSmooth ? Text("Smooth") : Text("Corner"))
                        .help(action)
                    }
                }
            } else if let converted = object.convertedToPath() {
                floatingCommands {
                    commandButton("Convert to Path", symbol: EditorSymbols.convertToPath) { edit(.replace(converted)) }
                }
            }
        }
    }

    private func floatingCommands<Commands: View>(@ViewBuilder _ commands: () -> Commands) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(content: commands).fixedSize(horizontal: true, vertical: false)
            ScrollView(.horizontal) {
                HStack(content: commands).fixedSize(horizontal: true, vertical: false)
            }
            .scrollIndicators(.hidden)
        }
        .buttonStyle(.plain)
        .tint(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.25))
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        .disabled(busy)
    }

    private func commitNodeEdit(_ object: CanvasObject?) {
        guard !busy, let object else { return }
        commitGesture(.transform(object)) { _ in }
    }

    private func footer(panelWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                if groupScope != nil {
                    commandButton("Exit Group", symbol: "arrow.up.left", action: leaveGroup)
                }
                Text("\(artboard.displayName) · \(artboard.width) × \(artboard.height) px")
                    .lineLimit(1)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .layoutPriority(-1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                panelButton(.layers, symbol: "square.3.layers.3d")
                panelButton(.inspector, symbol: "slider.horizontal.3")
            }
            .padding(.horizontal, 8)
            .frame(width: panelWidth)
        }
        .padding(.trailing, 16)
        .padding(.leading, 12)
        .frame(minHeight: 49)
        .tint(.white)
        .background(.bar)
    }

    private func panelButton(_ tab: Panel, symbol: String) -> some View {
        Button {
            panel = panel == tab ? nil : tab
        } label: {
            Label {
                Text(tab.rawValue)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } icon: {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
            }
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 9)
            .frame(minHeight: 44)
            .background(panel == tab ? Color.white.opacity(0.15) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.rawValue)
        .help(tab.rawValue)
        .accessibilityAddTraits(panel == tab ? .isSelected : [])
    }

    private func detailPanel(_ tab: Panel) -> some View {
        VStack(spacing: 0) {
            HStack {
                Label(tab.rawValue, systemImage: tab == .layers ? "square.3.layers.3d" : "slider.horizontal.3")
                    .font(.headline)
                Spacer()
                if tab == .layers && artboard.objects.contains(where: { $0.hidden || $0.locked }) {
                    Menu("Layer Options", systemImage: "ellipsis") {
                        if artboard.objects.contains(where: \.hidden) {
                            Button("Show All Objects") { edit(.revealAll) }
                        }
                        if artboard.objects.contains(where: \.locked) {
                            Button("Unlock All Objects") { edit(.unlockAll) }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .disabled(busy)
                }
                Button("Close Panel", systemImage: "xmark") {
                    panel = nil
                }
                .labelStyle(.iconOnly)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 50)
            Divider()
            switch tab {
            case .layers:
                LayerBrowser(artboard: artboard, images: images, highlighted: highlighted, collapsed: $collapsedGroups,
                             busy: busy, select: selectLayer, edit: edit)
            case .inspector:
                inspector
            }
        }
        .frame(maxHeight: .infinity)
        .background {
            Color(uiColor: .secondarySystemGroupedBackground).ignoresSafeArea(edges: .top)
        }
    }

    private func selectLayer(_ object: CanvasObject) {
        if selectingMultiple {
            guard let row = hierarchy.rows().first(where: { $0.id == object.id }), !row.hidden, !row.locked else { return }
            if groupScope != object.parentID {
                groupScope = object.parentID
                marked.removeAll()
            }
            tapObject(object.id)
        } else {
            groupScope = object.parentID
            select(object.id)
        }
    }

    private var highlighted: Set<UUID> {
        if selectingMultiple { return marked }
        return selected.map { Set([$0.id]) } ?? []
    }

    private func toggleMultipleSelection() {
        if selectingMultiple {
            selectingMultiple = false
            let single = marked.count == 1 ? marked.first : nil
            select(single ?? groupScope)
            marked.removeAll()
        } else {
            marked = highlighted
            selectingMultiple = true
        }
    }

    private func selectMarquee(_ ids: Set<UUID>) {
        if selectingMultiple || ids.count > 1 {
            selectingMultiple = true
            marked = ids
        } else {
            tapObject(ids.first)
        }
    }

    private func tapObject(_ id: UUID?) {
        if selectingMultiple {
            guard let id else {
                marked.removeAll()
                return
            }
            if !marked.insert(id).inserted { marked.remove(id) }
        } else {
            select(id ?? groupScope)
        }
    }

    private func leaveGroup() {
        guard let groupScope else { return }
        selectingMultiple = false
        marked.removeAll()
        self.groupScope = hierarchy.byID[groupScope]?.parentID
        select(groupScope)
    }

    private var cropCommands: some View {
        floatingCommands {
            commandButton("Reset Crop", symbol: "arrow.counterclockwise") {
                if let original = selected {
                    commitGesture(.crop(original: original, bounds: RasterCrop())) { _ in }
                }
            }
            .disabled(busy || selected?.raster?.crop == RasterCrop())
            commandButton("Done", symbol: "checkmark") { cropLayerID = nil }
                .disabled(busy)
        }
    }

    private func rasterToolButton(_ tool: RasterSelectionTool, caption: String, symbol: String) -> some View {
        let active = activeRasterSelectionLayer != nil && rasterSelectionTool == tool
        return toolButton(tool.rawValue, caption: caption, symbol: symbol, active: active) {
            if active {
                cancelRasterSelection()
            } else if let selected {
                if rasterSelectionLayerID != selected.id { cancelRasterSelection() }
                cropLayerID = nil
                setPathMode(.select)
                wandPending = false
                rasterSelectionMode = rasterSelection == nil ? .replace : .add
                lassoMode = .freehand
                rasterSelectionTool = tool
                rasterSelectionLayerID = selected.id
            }
        }
        .disabled(busy || selectingMultiple || selected?.raster == nil || !canEditSelectedRaster)
    }

    private var canEditSelectedRaster: Bool {
        guard let id = selected?.id, let row = hierarchy.rows().first(where: { $0.id == id }) else { return false }
        return !row.hidden && !row.locked
    }

    private var rasterSelectionCommands: some View {
        floatingCommands {
            if rasterSelectionTool == .lasso {
                lassoModeButton(.polygon, title: "Polygonal Lasso") {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.system(size: EditorSymbols.toolbarIconSize))
                }
                lassoModeButton(.magnetic, title: "Magnetic Lasso") { MagneticLassoIcon() }
                commandDivider
            }
            selectionModeButton(.add, title: "Add to Selection", symbol: "plus")
            selectionModeButton(.subtract, title: "Subtract from Selection", symbol: "minus")
                .disabled(rasterSelection == nil)
            if wandPending { ProgressView().accessibilityLabel("Selecting") }
            commandButton("Create Mask from Selection", symbol: "square.on.square") {
                applyRasterSelection(.createMask)
            }
            .disabled(!canEditRasterRegion)
            commandButton("Invert Selection", symbol: "circle.lefthalf.filled", action: invertRasterSelection)
                .disabled(!canEditRasterRegion)
            commandDivider
            commandButton("Copy Selection to Layer", symbol: "plus.square.on.square") { applyRasterSelection(.copy) }
                .disabled(!canEditRasterRegion)
            commandButton("Cut Selection", symbol: "scissors") { applyRasterSelection(.cut) }
                .disabled(!canEditRasterRegion)
            if canPasteRasterSelection { pasteSelectionButton }
            commandButton("Delete Selected Area", symbol: "trash") { applyRasterSelection(.delete) }
                .disabled(!canEditRasterRegion)
            commandButton("Deselect", symbol: "xmark", action: deselectRasterRegion)
        }
    }

    private func lassoModeButton<Icon: View>(_ mode: LassoDrawingMode, title: String,
                                           @ViewBuilder icon: () -> Icon) -> some View {
        let active = lassoMode == mode
        return Button { lassoMode = active ? .freehand : mode } label: {
            commandIcon { icon() }
                .background(active ? Color.primary.opacity(0.20) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(title)
    }

    private var canEditRasterRegion: Bool { rasterSelection != nil && !wandPending }

    private var pasteSelectionButton: some View {
        commandButton("Paste Selection", symbol: "doc.on.clipboard") { edit(.pasteRasterSelection) }
            .disabled(hierarchy.isLocked(artboard.insertionParent(for: selection)))
            .keyboardShortcut("v", modifiers: .command)
    }

    private func selectionModeButton(_ mode: RasterSelectionMode, title: String, symbol: String) -> some View {
        let active = rasterSelectionMode == mode
        return Button { rasterSelectionMode = active ? .replace : mode } label: {
            commandIcon(symbol)
                .background(active ? Color.primary.opacity(0.20) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(title)
    }

    private func applyRasterSelection(_ operation: RasterSelectionOperation) {
        guard let object = selected, activeRasterSelectionLayer == object.id,
              let rasterSelection, let rasterSelectionTool else { return }
        let snapshot = RasterSelectionSnapshot(boardID: artboard.id, layerID: object.id, tool: rasterSelectionTool,
                                              lassoMode: lassoMode, region: rasterSelection)
        edit(.rasterSelection(operation, snapshot))
    }

    private func invertRasterSelection() {
        guard let selection = rasterSelection, let raster = selected?.raster, let image = images[raster.id],
              let region = selection.rasterized(width: image.width, height: image.height) else { return }
        rasterSelection = region.inverted(inside: raster.crop).map(RasterSelectionRegion.wand)
        rasterSelectionMode = .replace
        selectionReset = UUID()
    }

    private func cancelRasterSelection() {
        brushMode = nil
        rasterSelectionLayerID = nil
        rasterSelectionTool = nil
        deselectRasterRegion()
    }

    private func deselectRasterRegion() {
        rasterSelection = nil
        rasterSelectionMode = .replace
        wandPending = false
        selectionReset = UUID()
    }

    @ViewBuilder
    private var selectionMenu: some View {
        if selectingMultiple || selected != nil || canPasteRasterSelection {
            floatingCommands {
                selectionCommands
                if canPasteRasterSelection { pasteSelectionButton }
            }
        }
    }

    private var selectionCommands: some View {
        HStack(spacing: 4) {
            if selectingMultiple {
                multiSelectionCommands
            } else if let selected {
                objectCommands(selected)
            }
        }
        .buttonStyle(.plain)
    }

    private var multiSelectionCommands: some View {
        HStack(spacing: 4) {
            Text("\(marked.count) selected")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            groupingButton("Group", grouped: true) {
                let ids = marked
                edit(.group(ids))
                selectingMultiple = false
                marked.removeAll()
            }
            .disabled(busy || marked.count < 2)
            booleanCommands
            commandButton("Clear Selection", symbol: EditorSymbols.clearSelection) { marked.removeAll() }
                .disabled(marked.isEmpty)
            commandDivider
            commandButton("Delete Selected Layers", symbol: EditorSymbols.delete) {
                edit(.deleteLayers(marked))
            }
            .disabled(busy || hierarchy.deletionSet(for: marked) == nil)
        }
    }

    private var booleanCommands: some View {
        Menu {
            ForEach(BooleanOperation.allCases, id: \.self) { operation in
                Button {
                    edit(.boolean(operation, marked, onSaved: {
                        selectingMultiple = false
                        marked.removeAll()
                    }))
                } label: {
                    Label(operation.rawValue, systemImage: EditorSymbols.booleanOperation(operation))
                }
            }
        } label: {
            commandIcon(EditorSymbols.boolean)
        }
        .accessibilityLabel("Boolean Operations")
        .help("Boolean Operations")
        .disabled(busy || hierarchy.booleanOperands(for: marked) == nil)
    }

    private func groupingButton(_ title: String, grouped: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            commandIcon { GroupingIcon(grouped: grouped) }
        }
        .accessibilityLabel(title)
        .help(title)
    }

    private func commandButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            commandIcon(symbol)
        }
        .accessibilityLabel(title)
        .help(title)
    }

    private func commandIcon(_ symbol: String) -> some View {
        commandIcon {
            Image(systemName: symbol).font(.system(size: EditorSymbols.toolbarIconSize))
        }
    }

    private func commandIcon<Icon: View>(@ViewBuilder _ icon: () -> Icon) -> some View {
        icon()
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var inspector: some View {
        let fontLayer: CanvasObject? = selected.flatMap { layer in
            guard !selectingMultiple, layer.id == fontPickerLayerID, layer.text != nil,
                  !hierarchy.isLocked(layer.id) else { return nil }
            return layer
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if selectingMultiple, !marked.isEmpty {
                    InspectorHeading(title: "\(marked.count) selected", symbol: "square.dashed", main: true)
                    transformHeading(marked)
                    let members = artboard.objects.filter { marked.contains($0.id) }
                    boundsReadout(members.flatMap { artboard.movableObjects(for: $0.id) ?? [] })
                } else if let selected {
                    selectedInspector(selected)
                } else {
                    Text("Select an object to see its properties.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
            .disclosureGroupStyle(InspectorDisclosureStyle())
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .allowsHitTesting(fontLayer == nil)
        .accessibilityHidden(fontLayer != nil)
        .overlay {
            if let fontLayer {
                inspectorFontPicker(for: fontLayer)
            }
        }
    }

    private func inspectorFontPicker(for layer: CanvasObject) -> some View {
        VStack(spacing: 0) {
            HStack {
                InspectorHeading(title: "Typeface", symbol: "textformat", main: true)
                Spacer()
                Button("Close Typeface", systemImage: "xmark") {
                    fontPickerLayerID = nil
                }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.leading, 8)
            Divider()
            TextFontPicker { family, postScriptName in
                guard !busy, fontPickerLayerID == layer.id, var settings = layer.text else { return }
                var updated = layer
                settings.fontFamily = family
                settings.fontPostScriptName = postScriptName
                updated.text = settings
                fontPickerLayerID = nil
                preview(updated)
            } cancel: {
                fontPickerLayerID = nil
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(!busy)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipped()
    }

    @ViewBuilder
    private func selectedInspector(_ selected: CanvasObject) -> some View {
        let hierarchy = LayerHierarchy(artboard.objects)
        let editingLocked = hierarchy.isLocked(selected.id)
        transformHeading([selected.id])
        if selected.kind == .group {
            let ids = hierarchy.descendants(of: selected.id)
            boundsReadout(artboard.objects.filter { ids.contains($0.id) && $0.kind != .group })
            appearanceInspector(selected, locked: editingLocked)
        } else {
            flipCommands(disabled: busy || editingLocked)
            TransformFields(object: selected, interaction: { interaction(.transform, $0) }, preview: preview)
                .id(selected.id)
                .disabled(busy || editingLocked)
            if selected.canRoundCorners || selected.kind == .polygon {
                ShapeGeometryFields(object: selected, interaction: { interaction(.shapeGeometry, $0) }, preview: preview)
                    .id(selected.id)
                    .disabled(busy || editingLocked)
            }
            Divider()
            if let placement = TextPlacement(source: selected),
               hierarchy.rows().first(where: { $0.id == selected.id })?.hidden == false {
                Button(placement.title, systemImage: "textformat") {
                    edit(.addTextFromShape(selected.id))
                }
                .buttonStyle(InspectorButtonStyle())
                .disabled(busy || editingLocked)
            }
            if let settings = selected.text {
                TextInspector(settings: settings, interaction: { interaction(.text, $0) }, openFonts: {
                    fontPickerLayerID = selected.id
                }) { updated in
                    var layer = selected
                    layer.text = updated
                    preview(layer)
                }
                .id(selected.id)
                .disabled(busy || editingLocked)
                if settings.baseline != nil {
                    Button("Reverse Path Direction", systemImage: "arrow.left.arrow.right") {
                        var layer = selected
                        layer.text?.reversedBaseline = settings.reversedBaseline == true ? nil : true
                        edit(.replace(layer))
                    }
                    .buttonStyle(InspectorButtonStyle())
                    .disabled(busy || editingLocked)
                }
                Button("Convert Text to Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                    do {
                        let outlined = try selected.outlinedText()
                        textOutlineMessage = nil
                        setPathMode(.select)
                        edit(.replace(outlined))
                    } catch {
                        textOutlineMessage = error.localizedDescription
                    }
                }
                .buttonStyle(InspectorButtonStyle())
                .disabled(busy || editingLocked || settings.content.isEmpty)
                if let textOutlineMessage {
                    Text(textOutlineMessage)
                        .foregroundStyle(.secondary)
                }
                Divider()
            }
            if selected.raster != nil {
                Button("Crop", systemImage: "crop") {
                    if activeCropLayer != nil { cropLayerID = nil }
                    else {
                        cancelRasterSelection()
                        setPathMode(.select)
                        cropLayerID = selected.id
                    }
                }
                .buttonStyle(InspectorButtonStyle(selected: activeCropLayer != nil))
                .accessibilityAddTraits(activeCropLayer != nil ? .isSelected : [])
                .disabled(busy || editingLocked || hierarchy.rows().first(where: { $0.id == selected.id })?.hidden != false)
                if let raster = selected.raster {
                    RemoveBackgroundButton(reference: raster, originalURL: originalURL, object: selected) { data in
                        var updated = selected
                        let mask = RasterLayerMask(shape: .foreground, foregroundPNG: data)
                        if raster.layerMask?.shape == .foreground && raster.layerMask?.bypassed == false {
                            updated.raster?.updateLayerMask(mask)
                        } else {
                            updated.raster?.applySelectionMask(mask)
                        }
                        cancelRasterSelection()
                        edit(.replace(updated))
                    }
                    .id(selected.id)
                    .disabled(busy || editingLocked || !canEditSelectedRaster || raster.layerMask?.locallyCorrected == true || raster.layerMask?.brushStrokes?.isEmpty == false)
                    if raster.layerMask?.shape == .foreground, raster.layerMask?.bypassed == false {
                        InspectorButtonRow {
                            maskBrushButton(.erase)
                            maskBrushButton(.restore)
                        }
                        .disabled(busy || !canEditSelectedRaster)
                        if brushMode != nil && canEditSelectedRaster {
                            InspectorSliderField(title: "Size", value: $maskBrushSize, range: 1...512,
                                                 defaultValue: 48, step: 1) { _ in }
                        }
                    }
                    ImageTraceButton(object: selected, reference: raster, originalURL: originalURL) { fills in
                        edit(.trace(source: selected, fills: fills))
                    }
                    .id(selected.id)
                    .disabled(busy || !canEditSelectedRaster)
                }
                ImageAdjustmentsInspector(
                    object: selected,
                    interaction: { interaction(.imageAdjustment($0), $1) },
                    curveInteraction: { interaction(.imageCurve, $0) },
                    preview: preview
                )
                .id(selected.id)
                .disabled(busy || editingLocked)
                RasterMaskInspector(mask: selected.raster?.layerMask) { mask in
                    cancelRasterSelection()
                    var updated = selected
                    updated.raster?.updateLayerMask(mask)
                    preview(updated)
                }
                .id(selected.id)
                .disabled(busy || editingLocked)
            }
            appearanceInspector(selected, locked: editingLocked)
        }
    }

    private func maskBrushButton(_ mode: MaskBrushMode) -> some View {
        Button(mode.rawValue) {
            let activate = brushMode != mode
            cancelRasterSelection()
            cropLayerID = nil
            setPathMode(.select)
            brushMode = activate ? mode : nil
        }
        .buttonStyle(InspectorButtonStyle(selected: brushMode == mode))
    }

    private func appearanceInspector(_ selected: CanvasObject, locked: Bool) -> some View {
        StyleInspector(
            object: selected,
            interaction: interaction, preview: preview,
            showGradientVector: {
                setPathMode(.select)
            }
        )
        .id(selected.id)
        .disabled(busy || locked)
    }

    private func transformHeading(_ ids: Set<UUID>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            InspectorHeading(title: "Transform", symbol: "arrow.up.left.and.arrow.down.right", main: true)
            InspectorHeading(title: "Align", symbol: EditorSymbols.alignment(.left))
            InspectorButtonRow {
                alignmentButton(.left, ids: ids)
                alignmentButton(.centerX, ids: ids)
                alignmentButton(.right, ids: ids)
                if ids.count >= 3 && alignmentReference != .key {
                    alignmentButton(.distributeX, ids: ids)
                }
            }
            InspectorButtonRow {
                alignmentButton(.top, ids: ids)
                alignmentButton(.centerY, ids: ids)
                alignmentButton(.bottom, ids: ids)
                if ids.count >= 3 && alignmentReference != .key { alignmentButton(.distributeY, ids: ids) }
            }
            if ids.count > 1 {
                LabeledContent("Align To") {
                    Picker("Align To", selection: $alignmentReference) {
                        ForEach(AlignmentReference.allCases) { target in Text(target.rawValue).tag(target) }
                    }
                    .labelsHidden()
                }
                if alignmentReference == .key {
                    LabeledContent("Key Object") {
                        Picker("Key Object", selection: $keyObject) {
                            Text("Choose").tag(nil as UUID?)
                            ForEach(artboard.objects.filter { ids.contains($0.id) }) { item in
                                Text(item.displayName).tag(Optional(item.id))
                            }
                        }
                        .labelsHidden()
                    }
                }
            }
        }
        .onChange(of: ids) { _, ids in
            if let keyObject, !ids.contains(keyObject) { self.keyObject = nil }
        }
    }

    private func flipCommands(disabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            InspectorHeading(title: "Flip", symbol: EditorSymbols.flipHorizontal)
            InspectorButtonRow {
                InspectorIconButton(title: "Flip Horizontally", symbol: EditorSymbols.flipHorizontal) {
                    edit(.flip(horizontal: true))
                }
                InspectorIconButton(title: "Flip Vertically", symbol: EditorSymbols.flipVertical) {
                    edit(.flip(horizontal: false))
                }
            }
        }
        .disabled(disabled)
    }

    private func alignmentButton(_ action: CanvasAlignment, ids: Set<UUID>) -> some View {
        InspectorIconButton(title: action.rawValue, symbol: EditorSymbols.alignment(action)) {
            edit(.align(ids, action, ids.count == 1 ? .artboard : alignmentReference, keyObject))
        }
        .disabled(busy || (ids.count > 1 && alignmentReference == .key && keyObject == nil)
                  || ids.contains { artboard.movableObjects(for: $0)?.isEmpty != false })
    }

    @ViewBuilder
    private func boundsReadout(_ members: [CanvasObject]) -> some View {
        let bounds = CanvasSnap.bounds(of: members)
        if !bounds.isNull {
            LabeledContent("X", value: formatBoundsValue(bounds.minX))
            LabeledContent("Y", value: formatBoundsValue(bounds.minY))
            LabeledContent("Width", value: formatBoundsValue(bounds.width))
            LabeledContent("Height", value: formatBoundsValue(bounds.height))
        }
    }

    private func formatBoundsValue(_ value: CGFloat) -> String {
        let format = FloatingPointFormatStyle<Double>().precision(.fractionLength(0...1))
        return Double(value).formatted(format)
    }

    private func objectCommands(_ selected: CanvasObject) -> some View {
        let hierarchy = LayerHierarchy(artboard.objects)
        let ancestorLocked = hierarchy.isLocked(selected.parentID)
        let editingLocked = ancestorLocked || selected.locked
        let siblings = hierarchy.directChildren(of: selected.parentID)
        return HStack(spacing: 4) {
            groupCommands(selected, locked: editingLocked)
            if selected.canOutlineStroke {
                commandButton("Outline Stroke", symbol: EditorSymbols.outlineStroke) { edit(.outlineStroke) }
                    .disabled(editingLocked || selected.hidden)
            }
            commandButton("Duplicate", symbol: "plus.square.on.square") { edit(.duplicate) }
                .disabled(editingLocked)
            commandDivider
            commandButton(selected.hidden ? "Show" : "Hide",
                          symbol: selected.hidden ? EditorSymbols.show : EditorSymbols.hide) { edit(.toggleHidden) }
                .disabled(ancestorLocked)
            commandButton(selected.locked ? "Unlock" : "Lock",
                          symbol: selected.locked ? EditorSymbols.unlock : EditorSymbols.lock) { edit(.toggleLock) }
                .disabled(ancestorLocked)
            commandDivider
            commandButton("Send Backward", symbol: EditorSymbols.sendBackward) { edit(.moveLayer(-1)) }
                .disabled(editingLocked || siblings.first?.id == selected.id)
            commandButton("Bring Forward", symbol: EditorSymbols.bringForward) { edit(.moveLayer(1)) }
                .disabled(editingLocked || siblings.last?.id == selected.id)
            commandDivider
            commandButton("Delete", symbol: EditorSymbols.delete) { edit(.delete) }
                .disabled(hierarchy.deletionSet(for: [selected.id]) == nil)
        }
        .disabled(busy)
    }

    @ViewBuilder
    private func groupCommands(_ selected: CanvasObject, locked: Bool) -> some View {
        if selected.kind == .group {
            commandButton("Edit Group", symbol: "folder") {
                groupScope = selected.id
                select(selected.id)
            }
            .disabled(selected.hidden || locked)
            groupingButton("Ungroup", grouped: false) { edit(.ungroup) }
                .disabled(locked)
        }
    }

    private var commandDivider: some View {
        Divider().frame(height: 20).accessibilityHidden(true)
    }
}

private struct TransformFields: View {
    let object: CanvasObject
    let interaction: (Bool) -> Void
    let preview: (CanvasObject) -> Void
    @State private var buffer: [String]
    @State private var originalSize: [Double]
    @State private var scrubbing = false
    @FocusState private var fieldFocus: Int?

    init(object: CanvasObject, interaction: @escaping (Bool) -> Void, preview: @escaping (CanvasObject) -> Void) {
        self.object = object
        self.interaction = interaction
        self.preview = preview
        _buffer = State(initialValue: Self.format(object))
        _originalSize = State(initialValue: [object.widthAtCreation ?? object.width,
                                            object.heightAtCreation ?? object.height])
    }

    var body: some View {
        VStack(spacing: 8) {
            field("X", index: 0)
            field("Y", index: 1)
            field("Width", index: 2)
            field("Height", index: 3)
            field("Angle", index: 4)
        }
        .onChange(of: buffer) { _, _ in
            if let editedObject, editedObject != object { preview(editedObject) }
        }
        .onChange(of: Self.values(object)) { _, values in
            let displayed = buffer.map(InspectorNumber.parse)
            if displayed != values.map(Optional<Double>.some) {
                buffer = values.map { String($0) }
            }
        }
        .onChange(of: fieldFocus != nil || scrubbing) { _, active in interaction(active) }
        .onDisappear { interaction(false) }
    }

    private func field(_ title: String, index: Int) -> some View {
        let adjustsSize = index == 2 || index == 3
        let limits: ClosedRange<Double> = adjustsSize ? 1...1_000_000 : -1_000_000...1_000_000
        return InspectorFieldRow(title: title) {
            InspectorNumericField(title: title, text: $buffer[index], focus: $fieldFocus,
                                  key: index, range: limits,
                                  defaultValue: adjustsSize ? originalSize[index - 2] : 0) { scrubbing = $0 }
        }
    }

    private var editedObject: CanvasObject? {
        let numbers = buffer.compactMap(InspectorNumber.parse)
        guard numbers.count == buffer.count else { return nil }
        var edited = object
        edited.x = numbers[0]
        edited.y = numbers[1]
        edited.width = numbers[2]
        edited.height = numbers[3]
        edited.rotation = numbers[4]
        return edited.isValid ? edited : nil
    }

    private static func format(_ object: CanvasObject) -> [String] {
        values(object).map { String($0) }
    }

    private static func values(_ object: CanvasObject) -> [Double] {
        [object.x, object.y, object.width, object.height, object.rotation]
    }
}

private struct RailRowHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 46
}

private extension EnvironmentValues {
    var railRowHeight: CGFloat {
        get { self[RailRowHeightKey.self] }
        set { self[RailRowHeightKey.self] = newValue }
    }
}

private struct RailRow: ViewModifier {
    @Environment(\.railRowHeight) private var height
    func body(content: Content) -> some View {
        content.frame(width: 52, height: height)
    }
}
