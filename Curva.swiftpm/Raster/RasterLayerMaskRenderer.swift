import CoreGraphics
import Foundation

enum RasterLayerMaskRenderer {
    private static let dimension = 256
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 12
        return cache
    }()

    static func image(for mask: RasterLayerMask) throws -> CGImage {
        let geometry = RasterMaskGeometry(mask: mask)
        let key = "\(mask.shape.rawValue):\(mask.position):\(mask.feather):\(mask.inverted):\(mask.angle ?? -360):\(geometry.origin.x):\(geometry.origin.y):\(mask.radialAspect ?? 1)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let position = mask.position / 100
        let feather = mask.feather / 100
        let linear = mask.shape != .radial
        let width = linear && abs(geometry.axis.dx) < 0.0001 ? 1 : dimension
        let height = linear && abs(geometry.axis.dy) < 0.0001 ? 1 : dimension
        let lower = position - feather / 2
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height)
        for row in 0..<height {
            let y = CGFloat(row) / CGFloat(max(1, height - 1))
            for column in 0..<width {
                let x = CGFloat(column) / CGFloat(max(1, width - 1))
                let distance = geometry.distance(to: CGPoint(x: x, y: y))
                let coverage: Double
                if feather == 0 {
                    coverage = distance <= position ? 1 : 0
                } else {
                    coverage = 1 - min(1, max(0, (distance - lower) / feather))
                }
                let alpha = mask.inverted ? 1 - coverage : coverage
                pixels.append(UInt8((alpha * 255).rounded()))
            }
        }
        let bytes = Data(pixels)
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { throw RasterError.adjustmentFailed }
        cache.setObject(image, forKey: key)
        return image
    }
}
