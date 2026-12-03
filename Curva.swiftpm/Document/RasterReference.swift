import Foundation

struct RasterCrop: Codable, Equatable, Sendable {
    var left = 0.0
    var top = 0.0
    var right = 0.0
    var bottom = 0.0

    var isValid: Bool {
        [left, top, right, bottom].allSatisfy { $0.isFinite && $0 >= 0 }
            && left + right <= 0.99 && top + bottom <= 0.99
    }
}

struct RasterReference: Codable, Equatable, Sendable {
    let id: UUID
    let format: RasterFormat
    let width: Int
    let height: Int
    let sha256: String
    var crop = RasterCrop()
    var adjustments: ImageAdjustments?

    var filename: String { "\(id.uuidString).\(format.fileExtension)" }

    var isValid: Bool {
        width > 0 && height > 0 && sha256.count == 64 && crop.isValid && adjustments?.isValid != false
    }
}

enum RasterFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case png = "PNG"
    case jpeg = "JPEG"

    var id: Self { self }
    var fileExtension: String { self == .png ? "png" : "jpg" }
}
