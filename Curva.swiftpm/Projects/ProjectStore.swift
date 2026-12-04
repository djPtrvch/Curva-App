import Foundation

struct StoredProject: Sendable, Identifiable {
    var id: UUID { document.id }
    let document: ProjectDocument
    let revision: UUID
    let recovered: Bool
}

struct ProjectListing: Sendable {
    var projects: [StoredProject] = []
    var unavailableCount = 0
}

struct ProjectNameConflict: Sendable {
    let candidate: String
    let size: ProjectSize
    let existing: StoredProject
    let suggestedName: String
    let matchCount: Int
}

enum ProjectCreation: Sendable {
    case created(StoredProject)
    case conflict(ProjectNameConflict)
}

actor ProjectStore {
    static let live = ProjectStore(
        root: URL.applicationSupportDirectory
            .appendingPathComponent("Curva", isDirectory: true)
            .appendingPathComponent("Projects", isDirectory: true)
    )

    private struct RevisionIndex: Codable {
        let current: UUID
        let previous: UUID?
    }

    private let root: URL
    private let fileManager = FileManager()

    init(root: URL) {
        self.root = root
    }

    func list() throws -> ProjectListing {
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        )

        var listing = ProjectListing()
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            do {
                listing.projects.append(try open(id))
            } catch {
                listing.unavailableCount += 1
            }
        }
        listing.projects.sort {
            if $0.document.modifiedAt == $1.document.modifiedAt {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.document.modifiedAt > $1.document.modifiedAt
        }
        return listing
    }

    func createCheckingName(_ input: String, size: ProjectSize) throws -> ProjectCreation {
        let name = try ProjectDocument.normalizedName(input)
        let projects = try list().projects
        let matches = projects.filter { $0.document.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        guard let existing = matches.first else { return .created(try create(name: name, size: size)) }

        var number = 2
        var suggestion: String
        repeat {
            let suffix = " \(number)"
            let prefix = String(name.prefix(120 - suffix.count))
            suggestion = prefix + suffix
            number += 1
        } while projects.contains(where: {
            $0.document.name.localizedCaseInsensitiveCompare(suggestion) == .orderedSame
        })
        return .conflict(ProjectNameConflict(candidate: name, size: size, existing: existing,
                                             suggestedName: suggestion, matchCount: matches.count))
    }

    func replaceForCreation(_ conflict: ProjectNameConflict) throws -> StoredProject {
        let fresh = try ProjectDocument(name: conflict.candidate, size: conflict.size)
        var document = conflict.existing.document
        document.name = fresh.name
        document.artboards = fresh.artboards
        return try save(document, over: conflict.existing)
    }

    func create(name: String, size: ProjectSize = .albumCover) throws -> StoredProject {
        let document = try ProjectDocument(name: name, size: size)
        let folder = projectFolder(document.id)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let staging = root.appendingPathComponent(".staging-\(document.id.uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: staging) }

        let saved = try publish(document, previous: nil, in: staging)
        try fileManager.moveItem(at: staging, to: folder)
        return saved
    }

    func open(_ id: UUID) throws -> StoredProject {
        let folder = projectFolder(id)
        let index = try read(RevisionIndex.self, at: indexURL(in: folder))

        do {
            let document = try readDocument(with: id, revision: index.current, in: folder)
            return StoredProject(document: document, revision: index.current, recovered: false)
        } catch let error as ProjectError {
            if case .unsupportedSchema = error { throw error }
        } catch {
            // The previous committed snapshot may still be readable.
        }

        guard let previous = index.previous else {
            throw ProjectError.noReadableRevision
        }
        let document = try readDocument(with: id, revision: previous, in: folder)
        return StoredProject(document: document, revision: previous, recovered: true)
    }

    func save(_ changes: ProjectDocument, over project: StoredProject) throws -> StoredProject {
        let committed = try open(project.id)
        guard changes.id == project.id, changes.createdAt == committed.document.createdAt else {
            throw ProjectError.invalidProject
        }
        guard committed.revision == project.revision else {
            throw ProjectError.changedOnDisk
        }
        var updated = changes
        updated.modifiedAt = committed.document.modifiedAt
        guard updated != committed.document else { return committed }
        updated.modifiedAt = Date()
        let folder = projectFolder(project.id)
        let saved = try publish(updated, previous: committed.revision, in: folder)
        removeOldRevisions(in: folder, keeping: [saved.revision, committed.revision])
        return saved
    }

    func assetFolder(for id: UUID) -> URL {
        projectFolder(id).appendingPathComponent("Assets", isDirectory: true)
    }

    func importRaster(
        _ prepared: PreparedRaster, into project: StoredProject, artboardID: UUID? = nil, parentID: UUID? = nil
    ) throws -> StoredProject {
        let current = try open(project.id)
        guard current.revision == project.revision else { throw ProjectError.changedOnDisk }
        var document = current.document
        let boardIndex = document.artboardIndex(for: artboardID)
        guard artboardID == nil || document.artboards[boardIndex].id == artboardID else {
            throw ProjectError.changedOnDisk
        }
        var artboard = document.artboards[boardIndex]
        let native = prepared.reference
        let scale = min(1, Double(artboard.width) * 0.8 / Double(native.width),
                        Double(artboard.height) * 0.8 / Double(native.height))
        let width = max(1, Double(native.width) * scale)
        let height = max(1, Double(native.height) * scale)
        var layer = CanvasObject(
            kind: .image, x: (Double(artboard.width) - width) / 2, y: (Double(artboard.height) - height) / 2,
            width: width, height: height
        )
        let hierarchy = LayerHierarchy(artboard.objects)
        if let parentID {
            guard hierarchy.byID[parentID]?.kind == .group, !hierarchy.isLocked(parentID) else {
                throw ProjectError.invalidProject
            }
        }
        layer.parentID = parentID
        layer.raster = native
        artboard.objects.append(layer)
        document.artboards[boardIndex] = artboard

        let assets = assetFolder(for: project.id)
        try fileManager.createDirectory(at: assets, withIntermediateDirectories: true)
        let url = assets.appendingPathComponent(native.filename)
        try prepared.original.write(to: url, options: .atomic)
        do {
            return try save(document, over: current)
        } catch {
            try? fileManager.removeItem(at: url)
            throw error
        }
    }

    func rasterSelectionClipboard(for layer: CanvasObject, in project: StoredProject) throws -> RasterSelectionClipboard {
        guard let raster = layer.raster else { throw ProjectError.invalidProject }
        let url = assetFolder(for: project.id).appendingPathComponent(raster.filename)
        let data = try Data(contentsOf: url)
        guard RasterIO.checksum(data) == raster.sha256 else { throw RasterError.invalidOriginal }
        return RasterSelectionClipboard(layer: layer, original: data)
    }

    func pasteRasterSelection(_ clipboard: RasterSelectionClipboard, as layer: CanvasObject,
                              into document: ProjectDocument, over project: StoredProject) throws -> StoredProject {
        guard let raster = layer.raster, clipboard.layer.raster == raster,
              RasterIO.checksum(clipboard.original) == raster.sha256 else { throw ProjectError.invalidProject }
        let assets = assetFolder(for: project.id)
        try fileManager.createDirectory(at: assets, withIntermediateDirectories: true)
        let url = assets.appendingPathComponent(raster.filename)
        let alreadyPresent = fileManager.fileExists(atPath: url.path)
        if alreadyPresent {
            let existing = try Data(contentsOf: url, options: .mappedIfSafe)
            guard RasterIO.checksum(existing) == raster.sha256 else { throw RasterError.invalidOriginal }
        } else {
            try clipboard.original.write(to: url, options: .atomic)
        }
        do {
            return try save(document, over: project)
        } catch {
            if !alreadyPresent { try? fileManager.removeItem(at: url) }
            throw error
        }
    }

    private func publish(_ document: ProjectDocument, previous: UUID?, in folder: URL) throws -> StoredProject {
        try document.validate()
        let revision = UUID()
        let url = revisionURL(revision, in: folder)
        do {
            try write(document, to: url)
            _ = try readDocument(with: document.id, revision: revision, in: folder)
            try write(RevisionIndex(current: revision, previous: previous), to: indexURL(in: folder))
        } catch {
            try? fileManager.removeItem(at: url)
            throw error
        }
        return StoredProject(document: document, revision: revision, recovered: false)
    }

    private func removeOldRevisions(in folder: URL, keeping revisions: Set<UUID>) {
        guard let files = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where file.pathExtension == "json" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  !revisions.contains(id) else { continue }
            try? fileManager.removeItem(at: file)
        }
    }

    private func projectFolder(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func indexURL(in folder: URL) -> URL {
        folder.appendingPathComponent("manifest.json")
    }

    private func revisionURL(_ revision: UUID, in folder: URL) -> URL {
        folder.appendingPathComponent("\(revision.uuidString).json")
    }

    private func readDocument(with id: UUID, revision: UUID, in folder: URL) throws -> ProjectDocument {
        let url = revisionURL(revision, in: folder)
        let data = try Data(contentsOf: url)
        let header = try JSONDecoder().decode(SchemaHeader.self, from: data)
        let document = try ProjectDocument.decode(contents: data, version: header.schemaVersion)
        guard document.id == id else { throw ProjectError.invalidProject }
        try document.validate()
        let assets = folder.appendingPathComponent("Assets", isDirectory: true)
        for object in document.artboards.flatMap(\.objects) {
            if let reference = object.raster,
               !fileManager.fileExists(atPath: assets.appendingPathComponent(reference.filename).path) {
                throw RasterError.invalidOriginal
            }
        }
        return document
    }

    private struct SchemaHeader: Decodable {
        let schemaVersion: Int
    }

    private func read<T: Decodable>(_ type: T.Type, at url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}

extension ProjectStore {
    static func checkRecovery() async -> ProbeResult {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CurvaFoundation-\(UUID().uuidString)", isDirectory: true)
        let store = ProjectStore(root: directory)
        defer { try? FileManager.default.removeItem(at: directory) }

        do {
            let original = try await store.create(name: "First Name")
            var edited = original.document
            edited.name = "Second Name"
            let changed = try await store.save(edited, over: original)
            let reopened = try await store.open(changed.id)
            guard reopened.document.name == "Second Name", !reopened.recovered else {
                return ProbeResult("Project recovery", false, "The latest revision did not reopen.")
            }

            let currentFile = directory.appendingPathComponent(changed.id.uuidString, isDirectory: true)
                .appendingPathComponent("\(changed.revision.uuidString).json")
            try Data("Incomplete JSON".utf8).write(to: currentFile, options: .atomic)
            let recovered = try await store.open(changed.id)
            guard recovered.recovered, recovered.document.name == "First Name" else {
                return ProbeResult("Project recovery", false, "The previous revision did not reopen.")
            }

            var restored = recovered.document
            restored.name = "Recovered Name"
            _ = try await store.save(restored, over: recovered)
            let saved = try await store.open(changed.id)
            let passed = saved.document.name == "Recovered Name" && !saved.recovered
            return ProbeResult("Project recovery", passed, "Reopened the latest save, recovered a damaged revision and saved again.")
        } catch {
            return ProbeResult("Project recovery", false, error.localizedDescription)
        }
    }
}

extension ProjectStore {
    static func checkNameConflicts() async -> ProbeResult {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CurvaNames-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProjectStore(root: directory)
        let initialSize = ProjectSize(width: 100, height: 80)
        let replacementSize = ProjectSize(width: 90, height: 70)
        do {
            guard case .created(let initial) = try await store.createCheckingName("Untitled", size: initialSize),
                  case .conflict(let conflict) = try await store.createCheckingName("untitled", size: replacementSize)
            else { return ProbeResult("Project name conflicts", false, "Expected one new project and one conflict.") }
            let unchanged = try await store.open(initial.id)
            guard case .created(let copy) = try await store.createCheckingName(conflict.suggestedName, size: replacementSize)
            else { return ProbeResult("Project name conflicts", false, "Save As suggestion already exists.") }
            let replacement = try await store.replaceForCreation(conflict)
            let listing = try await store.list()
            let safeConflict = unchanged.revision == initial.revision && conflict.existing.id == initial.id
            let saveAs = copy.id != initial.id && copy.document.name == "untitled 2"
            let replace = replacement.id == initial.id && replacement.document.artboards[0].width == replacementSize.width
                && replacement.revision != initial.revision && listing.projects.count == 2
            return ProbeResult("Project name conflicts", safeConflict && saveAs && replace,
                               "Conflict kept the original: \(safeConflict). Save As: \(saveAs). Replace: \(replace).")
        } catch {
            return ProbeResult("Project name conflicts", false, error.localizedDescription)
        }
    }
}
