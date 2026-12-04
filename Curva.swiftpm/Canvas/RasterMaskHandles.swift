import CoreGraphics
import Foundation

struct RasterMaskHandles {
    let object: CanvasObject
    let mask: RasterLayerMask
    let viewport: CanvasViewport

    private var geometry: RasterMaskGeometry { RasterMaskGeometry(mask: mask.editable) }

    var sourceFrame: CGRect { object.raster?.sourceFrame(in: object.localFrame) ?? object.localFrame }

    private func screenPoint(_ point: CGPoint) -> CGPoint {
        let frame = sourceFrame
        let local = CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
        return viewport.viewPoint(at: local.applying(object.documentTransform))
    }

    func grips(avoiding occupied: [CGPoint], dragging: (handle: GradientHandle, offset: CGFloat)? = nil)
        -> GradientVectorGrips {
        let geometry = self.geometry
        let center = screenPoint(geometry.center)
        var end = screenPoint(geometry.end)
        if hypot(end.x - center.x, end.y - center.y) < 1 {
            let side: CGFloat = mask.inverted ? -1 : 1
            let direction = screenPoint(CGPoint(x: geometry.center.x + side * 0.1, y: geometry.center.y))
            let dx = direction.x - center.x
            let dy = direction.y - center.y
            let length = max(0.0001, hypot(dx, dy))
            end = CGPoint(x: center.x + 25 * dx / length, y: center.y + 25 * dy / length)
        }
        let start = mask.shape == .radial ? center
            : CGPoint(x: 2 * center.x - end.x, y: 2 * center.y - end.y)
        return GradientVectorGrips(start: start, center: center, end: end, avoiding: occupied, dragging: dragging)
    }

    func editing(_ handle: GradientHandle, by delta: CGPoint) -> CanvasObject {
        guard delta != .zero else { return object }
        let geometry = self.geometry
        let initial = handle == .center ? geometry.center : geometry.end
        let screen = screenPoint(initial)
        let moved = CGPoint(x: screen.x + delta.x, y: screen.y + delta.y)
        let document = viewport.documentPoint(at: moved)
        let local = document.applying(object.documentTransform.inverted())
        let frame = sourceFrame
        let point = CGPoint(x: (local.x - frame.minX) / frame.width,
                            y: (local.y - frame.minY) / frame.height)
        var edited = object
        let mask = handle == .center ? geometry.movingCenter(to: point) : geometry.movingEnd(to: point)
        edited.raster?.layerMask = mask
        return edited
    }
}
