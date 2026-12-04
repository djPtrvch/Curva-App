import Foundation
import CoreGraphics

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
    var layerMask: RasterLayerMask?
    var previousSelectionMasks: [RasterLayerMask]? = nil

    var filename: String { "\(id.uuidString).\(format.fileExtension)" }

    var visibleMasks: [RasterLayerMask] {
        guard let layerMask, !layerMask.bypassed else { return [] }
        let stack = (previousSelectionMasks ?? []) + [layerMask]
        if let disabled = stack.lastIndex(where: { $0.bypassed }) {
            return Array(stack.dropFirst(disabled + 1))
        }
        return stack
    }

    mutating func applySelectionMask(_ mask: RasterLayerMask) {
        let existing = (previousSelectionMasks ?? []) + [layerMask].compactMap { $0 }
        previousSelectionMasks = existing.isEmpty ? nil : existing
        layerMask = mask
    }

    mutating func updateLayerMask(_ mask: RasterLayerMask?) {
        if mask == nil, layerMask?.shape == .foreground {
            var previous = previousSelectionMasks ?? []
            layerMask = previous.popLast()
            previousSelectionMasks = previous.isEmpty ? nil : previous
            return
        }
        if mask == nil || mask?.shape != layerMask?.shape { previousSelectionMasks = nil }
        layerMask = mask
    }

    func sourceFrame(in frame: CGRect) -> CGRect {
        let width = frame.width / CGFloat(1 - crop.left - crop.right)
        let height = frame.height / CGFloat(1 - crop.top - crop.bottom)
        return CGRect(x: frame.minX - width * CGFloat(crop.left), y: frame.minY - height * CGFloat(crop.top),
                      width: width, height: height)
    }

    var isValid: Bool {
        width > 0 && height > 0 && sha256.count == 64 && crop.isValid && adjustments?.isValid != false
            && layerMask?.isValid != false
            && previousSelectionMasks?.allSatisfy(\.isValid) != false
    }
}

enum RasterFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case png = "PNG"
    case jpeg = "JPEG"

    var id: Self { self }
    var fileExtension: String { self == .png ? "png" : "jpg" }
}
