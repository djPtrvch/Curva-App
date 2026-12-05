import PhotosUI
import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var liveEdit: LiveLayerEdit?
    @State private var inspectorInteractions: Set<InspectorInteraction> = []
    @State private var rasterClipboard: RasterSelectionClipboard?
    @State private var rasterSelectionRestoration: RasterSelectionRestoration?
    @State private var listing = ProjectListing()
    @State private var session: EditingSession?
    @State private var zoom = CanvasZoom(mode: .fit)
    @State private var showingCanvasAids = false
    @State private var closingProject = false
    @State private var selection: UUID?
    @State private var pathMode: PathEditMode = .select
    @State private var penDraft = PenDraft()
    @State private var activeArtboard: UUID?
    @State private var artboardRequest: ArtboardRequest?
    @State private var previews: [UUID: CGImage] = [:]
    @State private var importingFiles = false
    @State private var importingPhotos = false
    @State private var exportPresented = false
    @State private var photoSelection: PhotosPickerItem?
    @State private var nameRequest: NameRequest?
    @State private var showingDiagnostics = false
    @State private var showingSettings = false
    @State private var error: String?
    @State private var busy = false
    @State private var inspectorSave: Task<Bool, Never>?
    @State private var failedAutosaveID: UUID?

    private var editorBusy: Bool { busy && inspectorSave == nil }

    private let store = ProjectStore.live

    var body: some View {
        NavigationStack {
            Group {
                if let session {
                    editor(for: session)
                } else {
                    gallery
                }
            }
            .navigationTitle(session?.project.document.name ?? "Projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(session == nil ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if session == nil {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") {
                            showingSettings = true
                        }
                        .tint(.white)
                        Button("Diagnostics", systemImage: "stethoscope") {
                            showingDiagnostics = true
                        }
                        .tint(.white)
                        Button("New Project", systemImage: "plus") {
                            nameRequest = .create
                        }
                        .tint(.white)
                        .disabled(busy)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if editorBusy {
                    ProgressView()
                        .padding()
                        .accessibilityLabel("Accessing projects")
                }
            }
        }
        .preferredColorScheme(.dark)
        .task { await refresh() }
        .task(id: autosaveID) {
            guard let token = autosaveID else { return }
            do {
                try await Task.sleep(for: .milliseconds(850))
                guard !Task.isCancelled, autosaveID == token else { return }
                finishLiveEdit(automatically: true)
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
        .onChange(of: busy) { _, working in
            if !working, closingProject {
                if error == nil { closeProjectIfReady() }
                else { closingProject = false }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { finishLiveEdit() }
        }
        .sheet(item: $nameRequest) { request in
            ProjectNameSheet(request: request, store: store, onCreate: { project in
                session = EditingSession(project: project)
            }, onRename: { name in
                guard var document = session?.project.document else { return }
                document.name = name
                apply(.change(document, selection))
            })
        }
        .sheet(item: $artboardRequest) { request in
            if let document = session?.project.document {
                ArtboardSheet(request: request, number: document.artboards.count + 1, onSave: saveArtboard)
            }
        }
        .sheet(isPresented: $showingSettings) {
            InspectorSettings()
        }
        .sheet(isPresented: $showingDiagnostics) {
            DiagnosticsView()
        }
        .fileImporter(isPresented: $importingFiles, allowedContentTypes: [.png, .jpeg]) { result in
            switch result {
            case .success(let url):
                importRaster {
                    try await Task.detached(priority: .userInitiated) { try RasterIO.importFile(url) }.value
                }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    self.error = error.localizedDescription
                }
            }
        }
        .photosPicker(isPresented: $importingPhotos, selection: $photoSelection,
                      matching: .images, preferredItemEncoding: .current)
        .onChange(of: photoSelection) { _, item in
            guard let item else { return }
            photoSelection = nil
            importRaster {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw RasterError.invalidImage
                }
                return try await Task.detached(priority: .userInitiated) { try RasterIO.prepare(data) }.value
            }
        }
        .sheet(isPresented: $exportPresented) {
            if let project = session?.project {
                let board = currentArtboard(in: project.document)
                RasterExportSheet(
                    artboard: board, projectID: project.id,
                    name: project.document.artboards.count == 1
                        ? project.document.name : "\(project.document.name) – \(board.displayName)",
                    store: store
                )
            }
        }
        .alert("Curva", isPresented: Binding(
            get: { error != nil },
            set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private var gallery: some View {
        List {
            if listing.unavailableCount > 0 {
                Label(
                    "\(listing.unavailableCount) saved project(s) could not be opened.",
                    systemImage: "exclamationmark.triangle"
                )
            }

            if listing.projects.isEmpty, !busy {
                ContentUnavailableView("No Projects", systemImage: "square.stack")
            }

            ForEach(listing.projects) { project in
                Button {
                    openProject(project.id)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(project.document.name)
                            Text(project.document.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if project.recovered {
                            Text("Recovered")
                                .foregroundStyle(.secondary)
                        }
                        projectChevron("chevron.right")
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
        }
    }

    private func projectChevron(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 24, height: 24)
    }

    private func editor(for session: EditingSession) -> some View {
        let board = currentArtboard(in: session.project.document)
        let artboard = liveEdit?.previewing(board) ?? board
        let largePreviews = Set(artboard.objects.compactMap { layer -> UUID? in
            guard let raster = layer.raster, raster.visibleMasks.contains(where: { $0.shape == .foreground })
            else { return nil }
            return raster.id
        })
        return EditorWorkspace(
            artboard: artboard, selection: selection, images: previews, originalURL: { reference in
                let folder = await store.assetFolder(for: session.project.id)
                return folder.appendingPathComponent(reference.filename)
            }, zoom: zoom,
            busy: editorBusy,
            backButton: projectBackButton,
            header: { singleRow, railWidth in
                editorHeader(for: session, singleRow: singleRow, railWidth: railWidth)
            },
            select: { selection = $0 },
            edit: { action in finishLiveEdit(then: { editCanvas(action) }) },
            preview: previewLayer,
            interaction: updateInspectorInteraction,
            pathMode: $pathMode, penDraft: $penDraft,
            rasterSelectionRestoration: $rasterSelectionRestoration, canPasteRasterSelection: rasterClipboard != nil,
            commitGesture: commitCanvasGesture
        )
        .id(artboard.id)
        .task(id: [Set(artboard.objects.compactMap { $0.raster?.id }), largePreviews]) {
            await loadPreviews(for: session.project.id, artboard: artboard, large: largePreviews)
        }
    }

    private func editorHeader(for session: EditingSession, singleRow: Bool, railWidth: CGFloat) -> some View {
        let name = session.project.document.name
        return VStack(spacing: 0) {
            Group {
                if singleRow {
                    editorToolbar(for: session)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: .infinity)
                        .padding(.trailing, railWidth)
                        .overlay(alignment: .leading) {
                            editorTitle(name)
                                .frame(width: 140, alignment: .leading)
                                .padding(.leading, 14)
                        }
                } else {
                    VStack(spacing: 4) {
                        editorTitle(name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 14)
                        ViewThatFits(in: .horizontal) {
                            editorToolbar(for: session)
                                .fixedSize(horizontal: true, vertical: false)
                            ScrollView(.horizontal) {
                                editorToolbar(for: session).fixedSize(horizontal: true, vertical: false)
                            }
                            .scrollIndicators(.hidden)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.trailing, railWidth)
                    }
                }
            }
            .padding(.vertical, 4)
            .background {
                Rectangle().fill(.bar).ignoresSafeArea(edges: .top)
            }

            if session.project.recovered {
                Label("Curva recovered the previous saved revision.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.yellow)
                    .padding(8)
            }
        }
    }

    private var projectBackButton: some View {
        Button(action: requestProjectClose) {
            projectChevron("chevron.left")
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to Projects")
    }

    private func editorTitle(_ name: String) -> some View {
        HStack(spacing: 4) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityHeading(.h1)
                .accessibilityLabel(Text(name))
            Button {
                finishLiveEdit(then: { nameRequest = .rename(name) })
            } label: {
                Label("Rename Project", systemImage: EditorSymbols.pencil)
                    .labelStyle(.iconOnly)
                    .font(.system(size: EditorSymbols.toolbarIconSize))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(editorBusy)
        }
    }

    private func editorToolbar(for session: EditingSession) -> some View {
        let board = currentArtboard(in: session.project.document)
        let buttonWidth: CGFloat = horizontalSizeClass == .compact ? 33 : 42
        return HStack(spacing: 2) {
            Button {
                if pathMode == .pen { penDraft.undo() }
                else { finishLiveEdit(then: { apply(.undo) }) }
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .labelStyle(.iconOnly).frame(width: buttonWidth, height: 42)
            }
            .disabled(editorBusy || (pathMode == .pen ? penDraft.nodes.isEmpty :
                               liveEdit == nil && session.undoDocuments.isEmpty))

            Button {
                if pathMode == .pen { penDraft.redo() }
                else { apply(.redo) }
            } label: {
                Label("Redo", systemImage: "arrow.uturn.forward")
                    .labelStyle(.iconOnly).frame(width: buttonWidth, height: 42)
            }
            .disabled(editorBusy || (pathMode == .pen ? penDraft.redoNodes.isEmpty :
                               liveEdit != nil || session.redoDocuments.isEmpty))

            Button {
                showingCanvasAids.toggle()
            } label: {
                Label("Grid and Guides", systemImage: "grid")
                    .labelStyle(.iconOnly).frame(width: buttonWidth, height: 42)
            }
            .popover(isPresented: $showingCanvasAids) {
                CanvasAidPanel(artboard: board, busy: editorBusy) { aids in
                    finishLiveEdit(then: { editCanvas(.canvasAids(aids)) })
                }
                .frame(minWidth: 300, idealWidth: 330, minHeight: 390, idealHeight: 475)
                .presentationCompactAdaptation(.sheet)
            }

            Menu {
                Button("Fit Artboard") { zoom = CanvasZoom(mode: .fit) }
                Button("Actual Size (100%)") { zoom = CanvasZoom(mode: .actualSize) }
            } label: {
                Label("Zoom", systemImage: "magnifyingglass")
                    .labelStyle(.iconOnly).frame(width: buttonWidth, height: 42)
            }

            Divider()
                .frame(height: 20)
                .padding(.horizontal, 4)
                .accessibilityHidden(true)

            artboardMenu(for: session.project.document).frame(width: buttonWidth, height: 42)

            Button {
                finishLiveEdit(then: { exportPresented = true })
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .labelStyle(.iconOnly).frame(width: buttonWidth, height: 42)
            }
            .disabled(editorBusy)

            Menu {
                Button("Import from Photos", systemImage: "photo") { finishLiveEdit(then: { importingPhotos = true }) }
                Button("Import from Files", systemImage: "folder") { finishLiveEdit(then: { importingFiles = true }) }
            } label: {
                Label("Import", systemImage: EditorSymbols.importImage)
                    .labelStyle(.iconOnly).frame(width: buttonWidth, height: 42)
            }
            .disabled(editorBusy)

            Button {
                finishLiveEdit(then: { showingSettings = true })
            } label: {
                Label("Settings", systemImage: "gearshape")
                    .labelStyle(.iconOnly).frame(width: buttonWidth, height: 42)
            }
            .disabled(editorBusy)
        }
        .font(.system(size: EditorSymbols.toolbarIconSize))
        .buttonStyle(.plain)
        .tint(.white)
    }

    private func currentArtboard(in document: ProjectDocument) -> Artboard {
        document.artboards[document.artboardIndex(for: activeArtboard)]
    }

    private func artboardMenu(for document: ProjectDocument) -> some View {
        let current = currentArtboard(in: document)
        return Menu {
            ForEach(document.artboards, id: \.id) { board in
                Button {
                    finishLiveEdit(then: {
                        if activeArtboard != board.id {
                            pathMode = .select
                            penDraft = PenDraft()
                        }
                        activeArtboard = board.id
                        zoom = CanvasZoom(mode: .fit)
                        selection = nil
                    })
                } label: {
                    Label(board.displayName, systemImage: board.id == current.id ? "checkmark" : "rectangle")
                }
            }
            Divider()
            Button("New Artboard", systemImage: "plus") {
                finishLiveEdit(then: { artboardRequest = .new })
            }
            Button("Artboard Settings", systemImage: "slider.horizontal.3") {
                finishLiveEdit(then: {
                    if let document = session?.project.document {
                        artboardRequest = .edit(currentArtboard(in: document))
                    }
                })
            }
            Button(role: .destructive) {
                finishLiveEdit(then: { deleteArtboard(current.id) })
            } label: {
                Label("Delete Artboard", systemImage: "trash")
            }
            .disabled(document.artboards.count <= 1)
        } label: {
            Image(systemName: EditorSymbols.artboards)
        }
        .accessibilityLabel("Artboards")
        .disabled(editorBusy)
    }

    private func saveArtboard(_ artboard: Artboard) {
        guard !busy, var document = session?.project.document else { return }
        if let index = document.artboards.firstIndex(where: { $0.id == artboard.id }) {
            document.artboards[index] = artboard
        } else {
            document.artboards.append(artboard)
        }
        apply(.change(document, nil), focus: artboard.id)
    }

    private func deleteArtboard(_ id: UUID) {
        guard !busy, var document = session?.project.document, document.artboards.count > 1 else { return }
        document.artboards.removeAll { $0.id == id }
        apply(.change(document, nil))
    }

    private func loadPreviews(for projectID: UUID, artboard: Artboard, large: Set<UUID>) async {
        let references = artboard.objects.compactMap(\.raster)
        let folder = await store.assetFolder(for: projectID)
        var missing: [UUID: RasterReference] = [:]
        for reference in references {
            let limit = large.contains(reference.id) ? 2560 : 1024
            if let cached = previews[reference.id],
               max(cached.width, cached.height) == min(limit, max(reference.width, reference.height)) { continue }
            missing[reference.id] = reference
        }
        let requested = Array(missing.values)
        let decoded = await Task.detached(priority: .utility) {
            var decoded: [UUID: CGImage] = [:]
            for reference in requested {
                decoded[reference.id] = try? RasterIO.image(
                    at: folder.appendingPathComponent(reference.filename), reference: reference, preview: true, previewLimit: large.contains(reference.id) ? 2560 : 1024
                )
            }
            return decoded
        }.value
        guard !Task.isCancelled, let project = session?.project, project.id == projectID,
              currentArtboard(in: project.document).id == artboard.id else { return }
        let availableIDs = Set(references.map(\.id))
        previews = previews.filter { availableIDs.contains($0.key) }
        previews.merge(decoded) { _, new in new }
        if decoded.count != requested.count { error = RasterError.invalidOriginal.localizedDescription }
    }

    private func importRaster(_ prepare: @escaping () async throws -> PreparedRaster) {
        guard !busy, let current = session else { return }
        let board = currentArtboard(in: current.project.document)
        let boardID = board.id
        let parentID = board.insertionParent(for: selection)
        guard !LayerHierarchy(board.objects).isLocked(parentID) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try await prepare()
                let saved = try await store.importRaster(data, into: current.project, artboardID: boardID, parentID: parentID)
                let importedID = saved.document.artboards[saved.document.artboardIndex(for: boardID)].objects.last?.id
                var updated = current
                updated.record(saved, for: .change(saved.document, importedID))
                session = updated
                selection = importedID
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            listing = try await store.list()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openProject(_ id: UUID) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                session = EditingSession(project: try await store.open(id))
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func requestProjectClose() {
        guard session != nil, !closingProject else { return }
        closingProject = true
        closeProjectIfReady()
    }

    private func closeProjectIfReady() {
        guard closingProject, !busy else { return }
        finishLiveEdit(onFailure: { closingProject = false }, then: {
            closingProject = false
            session = nil
            pathMode = .select
            penDraft = PenDraft()
            showingCanvasAids = false
            zoom = CanvasZoom(mode: .fit)
            activeArtboard = nil
            selection = nil
            inspectorInteractions.removeAll()
            rasterSelectionRestoration = nil
            previews = [:]
            Task { await refresh() }
        })
    }

    private var autosaveID: UUID? {
        guard !busy, inspectorInteractions.isEmpty, let token = liveEdit?.updateID,
              failedAutosaveID != token else { return nil }
        return token
    }

    private func updateInspectorInteraction(_ interaction: InspectorInteraction, active: Bool) {
        if active {
            inspectorInteractions.insert(interaction)
        } else {
            inspectorInteractions.remove(interaction)
        }
    }

    private func previewLayer(_ object: CanvasObject) {
        guard !editorBusy, let project = session?.project, object.isValid else { return }
        let board = currentArtboard(in: project.document)
        let hierarchy = LayerHierarchy(board.objects)
        guard let original = hierarchy.byID[object.id], !hierarchy.isLocked(object.id) else { return }
        if let liveEdit, liveEdit.object.id != object.id || liveEdit.artboardID != board.id {
            finishLiveEdit(then: { previewLayer(object) })
            return
        }
        let displayed = liveEdit?.object ?? original
        var updated = object
        if let size = object.text?.size, let originalSize = original.text?.size, size != displayed.text?.size,
           object.text?.baseline == nil, object.text?.container == nil {
            updated.x = original.x
            updated.y = original.y
            updated.width = original.width
            updated.height = original.height
            updated = TextRenderer.expandedFrame(for: updated, from: originalSize) ?? updated
        }
        guard updated != displayed else { return }
        if updated == original, inspectorSave == nil {
            liveEdit = nil
        } else {
            liveEdit = LiveLayerEdit(artboardID: board.id, object: updated)
        }
    }

    private func finishLiveEdit(
        onFailure: (() -> Void)? = nil, automatically: Bool = false, then action: @escaping () -> Void = {}
    ) {
        if let inspectorSave {
            Task {
                if await inspectorSave.value { finishLiveEdit(onFailure: onFailure, then: action) }
                else { onFailure?() }
            }
            return
        }
        guard !busy else {
            onFailure?()
            return
        }
        guard let liveEdit, let current = session else {
            action()
            return
        }
        guard let document = liveEdit.applied(to: current.project.document) else {
            self.liveEdit = nil
            action()
            return
        }
        apply(.change(document, selection), clearing: liveEdit.updateID, automatically: automatically,
              onFailure: onFailure, then: action)
    }

    private func commitCanvasGesture(_ edit: CanvasGestureEdit, completion: @escaping (Bool) -> Void) {
        finishLiveEdit(onFailure: { completion(false) }, then: {
            guard var document = session?.project.document else {
                completion(false)
                return
            }
            let index = document.artboardIndex(for: activeArtboard)
            let focus: UUID?
            let changed: Bool
            switch edit {
            case .cut(let knife, let artboardID, let objectID):
                guard document.artboards[index].id == artboardID, selection == objectID else {
                    completion(false)
                    return
                }
                focus = objectID
                changed = knife.apply(to: &document.artboards[index], objectID: objectID)
            case .erase(let eraser, let artboardID, let scope):
                guard document.artboards[index].id == artboardID else {
                    completion(false)
                    return
                }
                focus = selection
                changed = eraser.apply(to: &document.artboards[index], scope: scope)
            case .addPath(var object, let artboardID):
                var workspace = document.artboards[index]
                let parent = workspace.insertionParent(for: selection)
                guard workspace.id == artboardID, object.kind == .path, object.isValid,
                      !LayerHierarchy(workspace.objects).isLocked(parent) else {
                    completion(false)
                    return
                }
                object.parentID = parent
                workspace.objects.append(object)
                changed = LayerHierarchy(workspace.objects).rows().count == workspace.objects.count
                document.artboards[index] = workspace
                focus = object.id
            case .move(let objects, let id):
                focus = id
                changed = document.artboards[index].translateObjects(objects, focused: id)
            case .warp(let original, let replacement):
                focus = original.id
                changed = document.artboards[index].applyWarp(from: original, to: replacement)
            case .crop(let original, let bounds):
                let board = document.artboards[index]
                guard selection == original.id, let layer = board.objects.firstIndex(of: original),
                      let row = LayerHierarchy(board.objects).rows().first(where: { $0.id == original.id }),
                      !row.hidden, !row.locked, let cropped = original.cropped(to: bounds),
                      cropped != original else {
                    completion(false)
                    return
                }
                focus = original.id
                changed = true
                document.artboards[index].objects[layer] = cropped
            case .transform(let object):
                focus = object.id
                changed = document.artboards[index].applyShapeTransform(object)
            case .guides(let artboardID, let aids):
                guard document.artboards[index].id == artboardID, aids.isValid else {
                    completion(false)
                    return
                }
                focus = selection
                changed = document.artboards[index].aids != aids
                document.artboards[index].aids = aids
            }
            guard changed else {
                completion(false)
                return
            }
            apply(.change(document, focus), onFailure: { completion(false) }, then: { completion(true) })
        })
    }

    private func editCanvas(_ edit: CanvasEdit) {
        guard !busy, var document = session?.project.document else { return }
        let boardIndex = document.artboardIndex(for: activeArtboard)
        var workspace = document.artboards[boardIndex]
        var nextSelection = selection

        if case .rasterSelection(let operation, let snapshot) = edit {
            editRasterSelection(operation, snapshot: snapshot, document: document, boardIndex: boardIndex)
            return
        } else if case .pasteRasterSelection = edit {
            pasteRasterSelection(document: document, boardIndex: boardIndex)
            return
        } else if case .canvasAids(let settings) = edit {
            guard settings.isValid else { return }
            workspace.aids = settings
        } else if case .align(let ids, let alignment, let reference, let key) = edit {
            guard workspace.align(ids, using: alignment, reference: reference, key: key) else { return }
        } else if case .deleteLayers(let ids) = edit {
            guard let removed = workspace.deleteLayers(ids) else { return }
            if let selection, removed.contains(selection) { nextSelection = nil }
        } else if case .group(let ids) = edit {
            guard let id = workspace.groupLayers(ids) else { return }
            nextSelection = id
        } else if case .boolean(let operation, let ids, let onSaved) = edit {
            do {
                nextSelection = try workspace.applyBoolean(operation, to: ids)
                document.artboards[boardIndex] = workspace
                apply(.change(document, nextSelection), then: onSaved)
            } catch {
                self.error = error.localizedDescription
            }
            return
        } else if case .move(let id, let placement, let artboardID) = edit {
            guard workspace.id == artboardID, workspace.moveLayer(id, to: placement) else { return }
            nextSelection = id
        } else if case .revealAll = edit {
            for index in workspace.objects.indices { workspace.objects[index].hidden = false }
        } else if case .unlockAll = edit {
            for index in workspace.objects.indices { workspace.objects[index].locked = false }
        } else if case .add(let kind) = edit {
            guard kind != .image, kind != .path else { return }
            let parentID = workspace.insertionParent(for: selection)
            guard !LayerHierarchy(workspace.objects).isLocked(parentID) else { return }
            let width = Double(workspace.width) * (kind == .text ? 0.68 : 0.23)
            let height = Double(workspace.height) * (kind == .text ? 0.28 : 0.17)
            let offset = Double(workspace.objects.count % 7) * 36
            var object = CanvasObject(
                kind: kind, x: (Double(workspace.width) - width) / 2 + offset,
                y: (Double(workspace.height) - height) / 2 + offset,
                width: max(1, width), height: max(1, height)
            )
            object.parentID = parentID
            if kind == .text {
                object.color = .graphite
                object.text = TextSettings(size: min(140, max(6, min(width, height) * 0.22)))
            } else if kind != .group {
                let yellow = RGBA(red: 1, green: 0.8, blue: 0.16, alpha: 1)
                var appearance = LayerStyle.fallback(for: object)
                if kind == .line { appearance.stroke.customColor = yellow }
                else { appearance.customFill = yellow }
                object.style = appearance
            }
            workspace.objects.append(object)
            guard LayerHierarchy(workspace.objects).rows().count == workspace.objects.count else { return }
            nextSelection = object.id
        } else {
            let editedID: UUID?
            switch edit {
            case .addTextFromShape(let id): editedID = id
            case .replace(let replacement): editedID = replacement.id
            case .layerVisibility(let id), .layerLock(let id), .renameLayer(let id, _): editedID = id
            default: editedID = selection
            }
            guard let index = workspace.objects.firstIndex(where: { $0.id == editedID }) else { return }
            let object = workspace.objects[index]
            let hierarchy = LayerHierarchy(workspace.objects)
            guard !hierarchy.isLocked(object.parentID) else { return }
            if object.locked {
                switch edit {
                case .toggleLock, .toggleHidden, .layerVisibility, .layerLock: break
                default: return
                }
            }

            switch edit {
            case .add, .group, .boolean, .move, .deleteLayers, .revealAll, .unlockAll, .canvasAids, .align,
                 .rasterSelection, .pasteRasterSelection:
                return
            case .addTextFromShape:
                guard hierarchy.rows().first(where: { $0.id == object.id })?.hidden == false,
                      let placement = TextPlacement(source: object),
                      let textLayer = placement.makeLayer(from: object) else { return }
                workspace.objects.insert(textLayer, at: index + 1)
                document.artboards[boardIndex] = workspace
                apply(.change(document, textLayer.id), then: {
                    penDraft = PenDraft()
                    pathMode = .select
                })
                return
            case .trace(let source, let fills):
                guard source == object, !object.hidden, !fills.isEmpty,
                      hierarchy.rows().first(where: { $0.id == object.id })?.hidden == false else { return }
                let layers = fills.enumerated().map { offset, fill in
                    var traced = CanvasObject(kind: .path, x: object.x, y: object.y, width: object.width, height: object.height)
                    traced.vectorPath = fill.path
                    traced.parentID = object.parentID
                    traced.rotation = object.rotation
                    traced.flippedHorizontally = object.flippedHorizontally
                    traced.flippedVertically = object.flippedVertically
                    traced.layerName = fills.count == 1 ? "Image Trace" : "Color \(offset + 1)"
                    var style = LayerStyle()
                    style.customFill = fill.color
                    style.opacity = object.style?.opacity ?? 1
                    traced.style = style
                    return traced
                }
                guard layers.allSatisfy(\.isValid) else { return }
                workspace.objects[index].hidden = true
                workspace.objects.insert(contentsOf: layers, at: index + 1)
                if layers.count == 1 {
                    nextSelection = layers[0].id
                } else {
                    guard let group = workspace.groupLayers(Set(layers.map(\.id))),
                          let groupIndex = workspace.objects.firstIndex(where: { $0.id == group }) else { return }
                    workspace.objects[groupIndex].layerName = "Image Trace"
                    nextSelection = group
                }
            case .replace(let replacement):
                guard replacement.id == object.id, replacement.isValid else { return }
                workspace.objects[index] = replacement
                nextSelection = replacement.id
            case .outlineStroke:
                guard let id = workspace.outlineStroke(object.id) else {
                    error = "Curva could not create an editable outline for this stroke."
                    return
                }
                nextSelection = id
            case .renameLayer(_, let name):
                guard let title = try? ProjectDocument.normalizedName(name), title != object.displayName else { return }
                if object.usesStrokeOutlineRims { workspace.objects[index].isStrokeOutline = true }
                workspace.objects[index].layerName = title == object.kind.rawValue ? nil : title
            case .duplicate:
                guard let id = workspace.duplicateLayer(object.id) else { return }
                nextSelection = id
            case .delete:
                guard workspace.deleteLayer(object.id) else { return }
                nextSelection = object.parentID
            case .moveLayer(let direction):
                guard workspace.moveSibling(object.id, direction: direction) else { return }
            case .ungroup:
                guard workspace.ungroup(object.id) else { return }
                nextSelection = object.parentID
            case .flip(let horizontal):
                guard object.kind != .group else { return }
                if horizontal { workspace.objects[index].flippedHorizontally.toggle() }
                else { workspace.objects[index].flippedVertically.toggle() }
            case .toggleLock, .layerLock:
                workspace.objects[index].locked.toggle()
            case .toggleHidden, .layerVisibility:
                workspace.objects[index].hidden.toggle()
            }
        }

        document.artboards[boardIndex] = workspace
        apply(.change(document, nextSelection))
    }

    private func editRasterSelection(_ operation: RasterSelectionOperation, snapshot: RasterSelectionSnapshot,
                                     document: ProjectDocument, boardIndex: Int) {
        guard let session, document.artboards[boardIndex].id == snapshot.boardID else { return }
        var document = document
        let board = document.artboards[boardIndex]
        let hierarchy = LayerHierarchy(board.objects)
        guard let index = board.objects.firstIndex(where: { $0.id == snapshot.layerID }),
              let row = hierarchy.rows().first(where: { $0.id == snapshot.layerID }),
              row.object.raster != nil, !row.hidden, !row.locked else { return }

        let original = board.objects[index]
        if case .createMask = operation {
            document.artboards[boardIndex].objects[index].raster?.applySelectionMask(snapshot.region.mask(inverted: false))
            apply(.rasterSelectionChange(document, original.id, snapshot))
            return
        }
        var extracted = original.copy(withID: UUID(), parent: original.parentID, offset: 0)
        extracted.layerName = "Selection"
        extracted.raster?.applySelectionMask(snapshot.region.mask(inverted: false))
        if case .copy = operation {
            document.artboards[boardIndex].objects.insert(extracted, at: index + 1)
            apply(.rasterSelectionChange(document, extracted.id, snapshot))
            return
        }

        document.artboards[boardIndex].objects[index].raster?.applySelectionMask(snapshot.region.mask(inverted: true))
        let edit = DocumentEdit.rasterSelectionChange(document, original.id, snapshot)
        if case .delete = operation {
            apply(edit)
            return
        }

        busy = true
        Task {
            do {
                let contents = try await store.rasterSelectionClipboard(for: extracted, in: session.project)
                busy = false
                apply(edit, then: { rasterClipboard = contents })
            } catch {
                busy = false
                self.error = error.localizedDescription
            }
        }
    }

    private func pasteRasterSelection(document: ProjectDocument, boardIndex: Int) {
        guard let current = session, let rasterClipboard else { return }
        let board = document.artboards[boardIndex]
        let parent = board.insertionParent(for: selection)
        guard !LayerHierarchy(board.objects).isLocked(parent) else { return }
        var layer = rasterClipboard.layer.copy(withID: UUID(), parent: parent, offset: 0)
        layer.x = (Double(board.width) - layer.width) / 2
        layer.y = (Double(board.height) - layer.height) / 2
        var document = document
        document.artboards[boardIndex].objects.append(layer)

        busy = true
        Task {
            defer { busy = false }
            do {
                let saved = try await store.pasteRasterSelection(rasterClipboard, as: layer, into: document, over: current.project)
                var updated = current
                updated.record(saved, for: .change(saved.document, layer.id))
                session = updated
                selection = layer.id
                rasterSelectionRestoration = RasterSelectionRestoration(selection: nil)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func apply(
        _ edit: DocumentEdit, focus boardID: UUID? = nil, clearing previewID: UUID? = nil,
        automatically: Bool = false, onFailure: (() -> Void)? = nil, then action: (() -> Void)? = nil
    ) {
        if let inspectorSave {
            Task {
                if await inspectorSave.value {
                    apply(edit, focus: boardID, clearing: previewID, onFailure: onFailure, then: action)
                } else {
                    onFailure?()
                }
            }
            return
        }
        guard !busy, let current = session, let target = current.target(for: edit), target != current.project.document else {
            onFailure?()
            return
        }
        busy = true
        let write = Task { @MainActor in
            do {
                let saved = try await store.save(target, over: current.project)
                var updated = current
                updated.record(saved, for: edit)
                session = updated
                if let previewID, liveEdit?.updateID == previewID {
                    liveEdit = nil
                }
                if !automatically {
                    var destination = boardID ?? activeArtboard
                    switch edit {
                    case .change(_, let nextSelection):
                        selection = nextSelection
                    case .rasterSelectionChange(_, let nextSelection, _):
                        selection = nextSelection
                        rasterSelectionRestoration = RasterSelectionRestoration(selection: nil)
                    case .undo:
                        if let snapshot = current.undoDocuments.last?.rasterSelection {
                            destination = snapshot.boardID
                            selection = snapshot.layerID
                            pathMode = .select
                            rasterSelectionRestoration = RasterSelectionRestoration(selection: snapshot)
                        }
                    case .redo:
                        if let snapshot = current.redoDocuments.last?.rasterSelection {
                            destination = snapshot.boardID
                            selection = current.redoDocuments.last?.redoSelection
                            pathMode = .select
                            rasterSelectionRestoration = RasterSelectionRestoration(selection: nil)
                        }
                    }
                    let board = saved.document.artboards[saved.document.artboardIndex(for: destination)]
                    if board.id != currentArtboard(in: current.project.document).id {
                        pathMode = .select
                        penDraft = PenDraft()
                    }
                    activeArtboard = board.id
                    if let selection, !board.objects.contains(where: { $0.id == selection }) {
                        self.selection = nil
                    }
                }
                inspectorSave = nil
                busy = false
                action?()
                return true
            } catch {
                if automatically { failedAutosaveID = previewID }
                inspectorSave = nil
                busy = false
                self.error = error.localizedDescription
                onFailure?()
                return false
            }
        }
        if automatically { inspectorSave = write }
    }
}

private enum DocumentEdit {
    case change(ProjectDocument, UUID?)
    case rasterSelectionChange(ProjectDocument, UUID, RasterSelectionSnapshot)
    case undo
    case redo
}

private struct EditingSession {
    struct HistoryEntry {
        let document: ProjectDocument
        var rasterSelection: RasterSelectionSnapshot? = nil
        var redoSelection: UUID? = nil
    }

    private(set) var project: StoredProject
    private(set) var undoDocuments: [HistoryEntry] = []
    private(set) var redoDocuments: [HistoryEntry] = []

    init(project: StoredProject) {
        self.project = project
    }

    func target(for edit: DocumentEdit) -> ProjectDocument? {
        switch edit {
        case .change(let document, _), .rasterSelectionChange(let document, _, _): document
        case .undo: undoDocuments.last?.document
        case .redo: redoDocuments.last?.document
        }
    }

    mutating func record(_ saved: StoredProject, for edit: DocumentEdit) {
        guard saved.revision != project.revision else { return }
        let previous = project.document
        project = saved
        switch edit {
        case .change, .rasterSelectionChange:
            var entry = HistoryEntry(document: previous)
            if case .rasterSelectionChange(_, let selection, let snapshot) = edit {
                entry.rasterSelection = snapshot
                entry.redoSelection = selection
            }
            undoDocuments.append(entry)
            if undoDocuments.count > 100 { undoDocuments.removeFirst() }
            redoDocuments.removeAll()
        case .undo:
            let entry = undoDocuments.removeLast()
            redoDocuments.append(HistoryEntry(document: previous, rasterSelection: entry.rasterSelection,
                                              redoSelection: entry.redoSelection))
        case .redo:
            let entry = redoDocuments.removeLast()
            undoDocuments.append(HistoryEntry(document: previous, rasterSelection: entry.rasterSelection,
                                              redoSelection: entry.redoSelection))
        }
    }
}

extension ContentView {
    static func checkRasterSelectionHistory() -> ProbeResult {
        let title = "Raster selection undo and redo"
        do {
            var original = try ProjectDocument(name: "Raster Selection History")
            var layer = CanvasObject(kind: .image, x: 0, y: 0, width: 40, height: 40)
            layer.raster = RasterReference(id: UUID(), format: .png, width: 40, height: 40,
                                          sha256: String(repeating: "0", count: 64))
            original.artboards[0].objects = [layer]
            let initial = StoredProject(document: original, revision: UUID(), recovered: false)
            let points = [
                PathPoint(CGPoint(x: 0, y: 0)), PathPoint(CGPoint(x: 0.75, y: 0)),
                PathPoint(CGPoint(x: 0.75, y: 0.75))
            ]
            let region = RasterSelectionRegion.lasso(RasterLasso(points: points))
            let snapshot = RasterSelectionSnapshot(boardID: original.artboards[0].id, layerID: layer.id,
                                                   tool: .lasso, lassoMode: .polygon, region: region)
            var changed = original
            changed.artboards[0].objects[0].raster?.applySelectionMask(region.mask(inverted: true))
            let deletion = StoredProject(document: changed, revision: UUID(), recovered: false)
            var session = EditingSession(project: initial)
            session.record(deletion, for: .rasterSelectionChange(changed, layer.id, snapshot))
            let undo = session.target(for: .undo) == original && session.undoDocuments.last?.rasterSelection == snapshot
            session.record(StoredProject(document: original, revision: UUID(), recovered: false), for: .undo)
            let redo = session.target(for: .redo) == changed && session.redoDocuments.last?.redoSelection == layer.id
            session.record(StoredProject(document: changed, revision: UUID(), recovered: false), for: .redo)
            let repeated = session.undoDocuments.last?.rasterSelection == snapshot
            return ProbeResult(title, undo && redo && repeated,
                               "Image and contour: \(undo). Redo: \(redo). Second undo: \(repeated).")
        } catch {
            return ProbeResult(title, false, error.localizedDescription)
        }
    }
}

private enum NameRequest: Identifiable {
    case create
    case rename(String)

    var id: String { title }

    var createsProject: Bool {
        if case .create = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .create: "New Project"
        case .rename: "Rename Project"
        }
    }

    var initialName: String {
        switch self {
        case .create: ""
        case .rename(let name): name
        }
    }

    var confirmation: String {
        switch self {
        case .create: "Create"
        case .rename: "Save"
        }
    }
}

private struct ProjectNameSheet: View {
    private enum Template: String, Identifiable {
        case album = "Album Cover"
        case square = "Square Post"
        case portrait = "Portrait Post"
        case story = "Story / Reel"
        case hd = "HD 720p"
        case fullHD = "Full HD 1080p"
        case ultraHD = "4K UHD"
        case a4 = "A4"
        case a3 = "A3"
        case letter = "US Letter"
        case custom = "Custom Size"

        var id: Self { self }

        var size: ProjectSize? {
            switch self {
            case .album: .albumCover
            case .square: ProjectSize(width: 1_080, height: 1_080)
            case .portrait: ProjectSize(width: 1_080, height: 1_350)
            case .story: ProjectSize(width: 1_080, height: 1_920)
            case .hd: ProjectSize(width: 1_280, height: 720)
            case .fullHD: ProjectSize(width: 1_920, height: 1_080)
            case .ultraHD: ProjectSize(width: 3_840, height: 2_160)
            case .a4: ProjectSize(width: 2_480, height: 3_508)
            case .a3: ProjectSize(width: 3_508, height: 4_961)
            case .letter: ProjectSize(width: 2_550, height: 3_300)
            case .custom: nil
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var template = Template.album
    @State private var width = "3000"
    @State private var height = "3000"
    @State private var working = false
    @State private var conflict: ProjectNameConflict?
    @State private var error: String?
    @FocusState private var nameFocused: Bool
    let request: NameRequest
    let store: ProjectStore
    let onCreate: (StoredProject) -> Void
    let onRename: (String) -> Void

    init(request: NameRequest, store: ProjectStore, onCreate: @escaping (StoredProject) -> Void,
         onRename: @escaping (String) -> Void) {
        self.request = request
        self.store = store
        self.onCreate = onCreate
        self.onRename = onRename
        _name = State(initialValue: request.initialName)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Project name", text: $name, prompt: Text(request.createsProject ? "Untitled" : "Project name"))
                    .focused($nameFocused)
                    .onSubmit(submit)
                if request.createsProject {
                    Picker("Template", selection: $template) {
                        Text(Template.album.rawValue).tag(Template.album)
                        Section("Social") {
                            templateOptions([.square, .portrait, .story])
                        }
                        Section("Video") {
                            templateOptions([.hd, .fullHD, .ultraHD])
                        }
                        Section("Print (300 ppi)") {
                            templateOptions([.a4, .a3, .letter])
                        }
                        Text(Template.custom.rawValue).tag(Template.custom)
                    }
                    if let preset = template.size {
                        LabeledContent("Size", value: "\(preset.width) × \(preset.height) px")
                    } else {
                        LabeledContent("Width (px)") {
                            TextField("Width", text: $width).keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent("Height (px)") {
                            TextField("Height", text: $height).keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                        }
                        if size == nil {
                            Text("Use up to 16,384 pixels per side and 40 megapixels total.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .disabled(working)
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(request.confirmation, action: submit)
                        .disabled(working || normalizedName == nil || (request.createsProject && size == nil))
                }
            }
        }
        .presentationDetents(request.createsProject ? [.medium, .large] : [.medium])
        .interactiveDismissDisabled(working)
        .alert("Project name already exists", isPresented: Binding(
            get: { conflict != nil },
            set: { if !$0 { conflict = nil } }
        ), presenting: conflict) { item in
            Button("Replace", role: .destructive) { replace(item) }
            Button("Save As") {
                name = item.suggestedName
                nameFocused = true
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            if item.matchCount > 1 {
                Text("Replace the most recently modified project named \(item.candidate), or choose a different name.")
            } else {
                Text("Replace \(item.candidate), or choose a different name.")
            }
        }
        .alert("Curva", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func templateOptions(_ templates: [Template]) -> some View {
        ForEach(templates) { preset in
            Text(preset.rawValue).tag(preset)
        }
    }

    private var normalizedName: String? {
        let entered = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = request.createsProject && entered.isEmpty ? "Untitled" : entered
        return try? ProjectDocument.normalizedName(resolved)
    }

    private var size: ProjectSize? {
        if let preset = template.size { return preset.isValid ? preset : nil }
        guard let w = Int(width.trimmingCharacters(in: .whitespacesAndNewlines)),
              let h = Int(height.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let custom = ProjectSize(width: w, height: h)
        return custom.isValid ? custom : nil
    }

    private func submit() {
        guard !working, let normalizedName else { return }
        if !request.createsProject {
            dismiss()
            onRename(normalizedName)
            return
        }
        guard let size else { return }
        nameFocused = false
        working = true
        Task {
            defer { working = false }
            do {
                switch try await store.createCheckingName(normalizedName, size: size) {
                case .created(let project):
                    open(project)
                case .conflict(let nameConflict):
                    conflict = nameConflict
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func replace(_ item: ProjectNameConflict) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do {
                open(try await store.replaceForCreation(item))
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func open(_ project: StoredProject) {
        dismiss()
        onCreate(project)
    }
}
