import CoreGraphics
import Foundation

enum ImageTrace {
    enum Failure: LocalizedError {
        case empty, complex
        var errorDescription: String? {
            switch self {
            case .empty: "No silhouette found."
            case .complex: "This silhouette exceeds the editable path limit."
            }
        }
    }

    static func fills(url: URL, reference: RasterReference) throws -> [TraceFill] {
        let image = try RasterIO.image(at: url, reference: reference, preview: true,
                                       previewLimit: RasterWandRegion.maximumDimension)
        let adjusted = try RasterAdjustmentRenderer.render(image, reference: reference)
        let crop = reference.crop
        let width = max(1, Int((Double(image.width) * (1 - crop.left - crop.right)).rounded()))
        let height = max(1, Int((Double(image.height) * (1 - crop.top - crop.bottom)).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { raw in
            let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: SceneRenderer.colorSpace, bitmapInfo: format)
            else { throw RasterError.adjustmentFailed }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            let frame = CanvasObject(kind: .image, x: 0, y: 0, width: Double(width), height: Double(height))
            try SceneRenderer.drawImage(adjusted, object: frame, reference: reference, in: context)
        }
        try Task.checkCancellation()
        return try TracePalette.fills(pixels, width: width, height: height)
    }

    static func contour(_ bits: Data, width: Int, height: Int) throws -> VectorPath {
        guard bits.contains(where: { $0 != 0 }) else { throw Failure.empty }
        let region = RasterWandRegion(width: width, height: height, bits: bits)
        var contours: [[PathNode]] = []
        var count = 0
        try region.forEachPixelContour { vertices, _ in
            try Task.checkCancellation()
            let points = vertices.map { CGPoint(x: $0.x * CGFloat(width), y: $0.y * CGFloat(height)) }
            let anchors = TracePolygon.anchors(points)
            count += anchors.count
            guard count <= VectorPath.maximumNodes else { throw Failure.complex }
            contours.append(anchors.map { PathNode(anchor: CGPoint(x: $0.x / CGFloat(width), y: $0.y / CGFloat(height))) })
        }
        let result = VectorPath(contours: contours, closed: true)
        guard result.isValid else { throw Failure.empty }
        return result
    }
}
