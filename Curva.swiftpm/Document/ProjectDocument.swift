import Foundation

struct Artboard: Codable, Equatable, Sendable {
    let id: UUID
    var width: Int
    var height: Int
    var objects: [CanvasObject] = []
    var name: String?
    var background: ObjectColor?
    var aids: ArtboardAids?

    var displayName: String { name ?? "Artboard" }
}

struct ProjectDocument: Codable, Equatable, Sendable {
    static let currentSchema = 34

    private(set) var schemaVersion: Int
    let id: UUID
    var name: String
    let createdAt: Date
    var modifiedAt: Date
    var artboards: [Artboard]

    init(name: String, size: ProjectSize = .albumCover) throws {
        guard size.isValid else { throw ProjectError.invalidSize }
        let now = Date()
        schemaVersion = Self.currentSchema
        id = UUID()
        self.name = try Self.normalizedName(name)
        createdAt = now
        modifiedAt = now
        artboards = [Artboard(id: UUID(), width: size.width, height: size.height, name: "Artboard 1")]
    }

    private struct LegacyDocument: Decodable {
        struct LegacyArtboard: Decodable {
            let id: UUID
            let width: Int
            let height: Int
        }

        let id: UUID
        let name: String
        let createdAt: Date
        let modifiedAt: Date
        let artboards: [LegacyArtboard]
    }

    static func decode(contents data: Data, version: Int) throws -> Self {
        let decoder = JSONDecoder()
        switch version {
        case 1:
            let legacy = try decoder.decode(LegacyDocument.self, from: data)
            return Self(legacy: legacy)
        case 2...10:
            var legacy = try decoder.decode(Self.self, from: data)
            legacy.schemaVersion = currentSchema
            for board in legacy.artboards.indices {
                for index in legacy.artboards[board].objects.indices {
                    guard var style = legacy.artboards[board].objects[index].style,
                          style.fill.gradientFill || style.gradient.hasLegacyGradientEdits else { continue }
                    style.gradient.preserveLegacyStops()
                    legacy.artboards[board].objects[index].style = style
                }
            }
            return legacy
        case 11...31:
            var legacy = try decoder.decode(Self.self, from: data)
            legacy.schemaVersion = currentSchema
            for board in legacy.artboards.indices {
                for index in legacy.artboards[board].objects.indices {
                    if let mask = legacy.artboards[board].objects[index].raster?.layerMask {
                        legacy.artboards[board].objects[index].raster?.layerMask = mask.editable
                    }
                }
            }
            return legacy
        case 32...33:
            var document = try decoder.decode(Self.self, from: data)
            document.schemaVersion = currentSchema
            return document
        case currentSchema:
            return try decoder.decode(Self.self, from: data)
        default:
            throw ProjectError.unsupportedSchema(version)
        }
    }

    private init(legacy: LegacyDocument) {
        schemaVersion = Self.currentSchema
        id = legacy.id
        name = legacy.name
        createdAt = legacy.createdAt
        modifiedAt = legacy.modifiedAt
        artboards = legacy.artboards.map { Artboard(id: $0.id, width: $0.width, height: $0.height) }
    }

    func artboardIndex(for id: UUID?) -> Int {
        artboards.firstIndex { $0.id == id } ?? artboards.startIndex
    }

    static func normalizedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 120 else {
            throw ProjectError.invalidName
        }
        return trimmed
    }

    func validate() throws {
        guard schemaVersion == Self.currentSchema else {
            throw ProjectError.unsupportedSchema(schemaVersion)
        }
        guard
            try Self.normalizedName(name) == name,
            !artboards.isEmpty,
            Set(artboards.map(\.id)).count == artboards.count,
            artboards.allSatisfy({ artboard in
                artboard.width > 0 && artboard.height > 0
                    && (artboard.aids?.isValid ?? true)
                    && Set(artboard.objects.map(\.id)).count == artboard.objects.count
                    && artboard.objects.allSatisfy(\.isValid)
                    && LayerHierarchy(artboard.objects).rows().count == artboard.objects.count
            })
        else {
            throw ProjectError.invalidProject
        }
    }
}

enum ProjectError: LocalizedError {
    case invalidName
    case invalidSize
    case invalidProject
    case unsupportedSchema(Int)
    case noReadableRevision
    case changedOnDisk

    var errorDescription: String? {
        switch self {
        case .invalidName:
            "Enter a project name between 1 and 120 characters."
        case .invalidSize:
            "Enter a size within 16,384 pixels per side and 40 megapixels total."
        case .invalidProject:
            "The project document is invalid."
        case .unsupportedSchema(let version):
            "This project uses document version \(version), which this build cannot open."
        case .noReadableRevision:
            "Curva could not read a saved version of this project."
        case .changedOnDisk:
            "This project changed in another window. Close it and reopen it before editing."
        }
    }
}

struct ProjectSize: Equatable, Sendable {
    let width: Int
    let height: Int

    static let albumCover = Self(width: 3_000, height: 3_000)

    var isValid: Bool {
        (1...16_384).contains(width) && (1...16_384).contains(height) && width <= 40_000_000 / height
    }
}
