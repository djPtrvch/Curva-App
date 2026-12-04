import CoreGraphics
import Foundation

enum MaskBrushMode: String, Codable, Sendable {
    case erase = "Erase"
    case restore = "Restore"
}

struct MaskBrushStroke: Codable, Equatable, Sendable {
    var id = UUID()
    let mode: MaskBrushMode
    let size: Double
    var points: [PathPoint]
}

enum RasterMaskBrush {
    private static let cache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    static func render(base: CGImage, strokes: [MaskBrushStroke], reference: RasterReference,
                       width: Int, height: Int) throws -> CGImage {
        guard let last = strokes.last else { return base }
        let key = "\(last.id):\(last.points.count):\(width):\(height):\(reference.id)" as NSString
        if let result = cache.object(forKey: key) { return result }
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        else { throw RasterError.adjustmentFailed }
        let w = CGFloat(width), h = CGFloat(height)
        c.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))
        c.translateBy(x: 0, y: h)
        c.scaleBy(x: w / CGFloat(reference.width), y: -h / CGFloat(reference.height))
        c.setLineCap(.round)
        c.setLineJoin(.round)
        for stroke in strokes {
            guard let first = stroke.points.first else { continue }
            func pixel(_ p: PathPoint) -> CGPoint {
                CGPoint(x: p.x * Double(reference.width), y: p.y * Double(reference.height))
            }
            let gray: CGFloat = stroke.mode == .restore ? 1 : 0
            c.setStrokeColor(gray: gray, alpha: 1)
            c.setFillColor(gray: gray, alpha: 1)
            let start = pixel(first)
            let diameter = CGFloat(stroke.size)
            c.fillEllipse(in: CGRect(x: start.x - diameter/2, y: start.y - diameter/2,
                                     width: diameter, height: diameter))
            c.setLineWidth(diameter)
            c.beginPath()
            c.move(to: start)
            for point in stroke.points.dropFirst() { c.addLine(to: pixel(point)) }
            c.strokePath()
        }
        guard let output = c.makeImage() else { throw RasterError.adjustmentFailed }
        cache.setObject(output, forKey: key, cost: width * height)
        return output
    }
}
