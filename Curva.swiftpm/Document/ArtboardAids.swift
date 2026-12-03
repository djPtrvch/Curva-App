import Foundation

enum GuideAxis: String, Codable, CaseIterable, Identifiable, Sendable {
    case vertical = "Vertical"
    case horizontal = "Horizontal"

    var id: Self { self }
}

struct ArtboardGuide: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let axis: GuideAxis
    var position: Double

    init(axis: GuideAxis, position: Double) {
        id = UUID()
        self.axis = axis
        self.position = position
    }
}

struct ArtboardAids: Codable, Equatable, Sendable {
    var showGrid = false
    var showRulers: Bool?
    var gridSpacing = 100
    var showGuides = true
    var snapToGrid = false
    var snapToGuides = false
    var snapToObjects = false
    var snapToArtboard = false
    var guides: [ArtboardGuide] = []
    var snapGuidesToRuler: Bool?
    var snapGuidesToGrid: Bool?

    static let maximumGuides = 64

    var isValid: Bool {
        (5...2_000).contains(gridSpacing) && guides.count <= Self.maximumGuides
            && Set(guides.map(\.id)).count == guides.count
            && guides.allSatisfy { $0.position.isFinite && (0...16_384).contains($0.position) }
    }

    var rulersVisible: Bool { showRulers ?? true }

    var snapping: Bool { snapToGrid || snapToGuides || snapToObjects || snapToArtboard }
}
