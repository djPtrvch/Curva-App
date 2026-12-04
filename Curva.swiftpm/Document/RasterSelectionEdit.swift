import Foundation

enum LassoDrawingMode: Equatable {
    case freehand, polygon, magnetic
}

enum RasterSelectionOperation {
    case copy, cut, delete, createMask
}

struct RasterSelectionSnapshot: Equatable {
    let boardID: UUID
    let layerID: UUID
    let tool: RasterSelectionTool
    let lassoMode: LassoDrawingMode
    let region: RasterSelectionRegion
}

struct RasterSelectionRestoration: Equatable {
    let id = UUID()
    let selection: RasterSelectionSnapshot?
}

struct RasterSelectionClipboard: Sendable {
    let layer: CanvasObject
    let original: Data
}

extension RasterSelectionRegion {
    func mask(inverted: Bool) -> RasterLayerMask {
        switch self {
        case .lasso(let lasso):
            var mask = RasterLayerMask(shape: .lasso, inverted: inverted)
            mask.lasso = lasso
            return mask
        case .wand(let region):
            var mask = RasterLayerMask(shape: .wand, inverted: inverted)
            mask.wand = region
            return mask
        }
    }
}
