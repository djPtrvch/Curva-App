import CoreGraphics
import Foundation

enum ShapeKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case rectangle = "Rectangle"
    case roundedRectangle = "Rounded Rectangle"
    case ellipse = "Ellipse"
    case polygon = "Polygon"
    case line = "Line"
    case path = "Path"
    case image = "Image"
    case text = "Text"
    case group = "Group"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .rectangle: "rectangle"
        case .roundedRectangle: "rectangle.roundedtop"
        case .ellipse: "oval"
        case .polygon: "pentagon"
        case .line: "line.diagonal"
        case .path: "point.topleft.down.to.point.bottomright.curvepath"
        case .image: "photo"
        case .text: "textformat"
        case .group: "folder"
        }
    }
}

enum ObjectColor: String, CaseIterable, Codable, Identifiable, Sendable {
    case graphite, blue, purple, orange, green, white

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

struct CanvasObject: Codable, Equatable, Identifiable, Sendable {
    private(set) var id: UUID
    private(set) var kind: ShapeKind
    var color: ObjectColor = .blue
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    private(set) var widthAtCreation: Double?
    private(set) var heightAtCreation: Double?
    var rotation: Double = 0
    var flippedHorizontally = false
    var flippedVertically = false
    var locked = false
    var hidden = false
    var raster: RasterReference?
    var text: TextSettings?
    var style: LayerStyle?
    var parentID: UUID?
    var layerName: String?
    var cornerRadii: CornerRadii?
    var uniformCornerRadius: Double?
    var polygon: PolygonSettings?
    var vectorPath: VectorPath?
    var isStrokeOutline: Bool?

    var isOpenPath: Bool { kind == .line || vectorPath?.closed == false }

    var displayName: String { layerName ?? kind.rawValue }

    var isValid: Bool {
        [x, y, width, height, rotation].allSatisfy { $0.isFinite && abs($0) <= 1_000_000 }
            && width >= 1 && height >= 1
            && (widthAtCreation.map { (1...1_000_000).contains($0) } ?? true)
            && (heightAtCreation.map { (1...1_000_000).contains($0) } ?? true)
            && (kind == .image ? raster?.isValid == true : raster == nil)
            && (kind == .text ? text?.isValid == true : text == nil)
            && (style?.isValid ?? true)
            && (kind == .path ? vectorPath?.isValid == true : vectorPath == nil)
            && (kind == .polygon ? polygon?.isValid == true : polygon == nil)
            && (uniformCornerRadius.map { canRoundCorners && CornerRadii.radiusRange.contains($0) } ?? true)
            && (cornerRadii.map { canRoundCorners && $0.isValid } ?? true)
            && (layerName == nil || (try? ProjectDocument.normalizedName(layerName ?? "")) == layerName)
    }

    func copy(withID id: UUID, parent: UUID?, offset: Double) -> Self {
        var replica = self
        replica.id = id
        replica.parentID = parent
        if kind != .group {
            replica.x += offset
            replica.y += offset
        }
        return replica
    }

    init(kind: ShapeKind, x: Double, y: Double, width: Double, height: Double) {
        id = UUID()
        self.kind = kind
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        widthAtCreation = width
        heightAtCreation = height
        if kind == .polygon { polygon = PolygonSettings() }
    }
}

extension CanvasObject {
    func cropped(to crop: RasterCrop) -> CanvasObject? {
        guard var raster, crop.isValid else { return nil }
        let original = raster.crop
        if original == crop { return self }
        let fullWidth = width / (1 - original.left - original.right)
        let fullHeight = height / (1 - original.top - original.bottom)
        let deltaX = ((crop.left - crop.right) - (original.left - original.right)) * fullWidth / 2
        let deltaY = ((crop.top - crop.bottom) - (original.top - original.bottom)) * fullHeight / 2
        let localX = flippedHorizontally ? -deltaX : deltaX
        let localY = flippedVertically ? -deltaY : deltaY
        let angle = rotation * Double.pi / 180

        var edited = self
        raster.crop = crop
        edited.raster = raster
        edited.width = fullWidth * (1 - crop.left - crop.right)
        edited.height = fullHeight * (1 - crop.top - crop.bottom)
        edited.x += (width - edited.width) / 2 + localX * cos(angle) - localY * sin(angle)
        edited.y += (height - edited.height) / 2 + localX * sin(angle) + localY * cos(angle)
        return edited.isValid ? edited : nil
    }
}

extension CanvasObject {
    func convertedToPath() -> Self? {
        switch kind {
        case .rectangle, .roundedRectangle, .ellipse, .polygon, .line:
            break
        case .path, .image, .text, .group:
            return nil
        }
        guard let path = VectorPath(converting: localPath, in: localFrame) else { return nil }
        return replacingGeometry(with: path)
    }

    func replacingGeometry(with path: VectorPath) -> Self? {
        var converted = self
        converted.kind = .path
        if kind != .path { converted.layerName = displayName }
        converted.vectorPath = path
        converted.style = style ?? .fallback(for: self)
        converted.cornerRadii = nil
        converted.uniformCornerRadius = nil
        converted.polygon = nil
        return converted.isValid ? converted : nil
    }
}
