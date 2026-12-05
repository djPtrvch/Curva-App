import CoreGraphics
import Foundation

enum RasterWandRenderer {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    static func image(for region: RasterWandRegion, inverted: Bool) throws -> CGImage {
        let key = "\(region.id.uuidString):\(inverted)" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard region.isValid else { throw RasterError.adjustmentFailed }
        let count = region.width * region.height
        let bytes: Data
        if let alpha = region.alpha, !inverted {
            bytes = alpha
        } else {
            var values = Data(count: count)
            for index in values.indices {
                let value = region.coverage(index)
                values[index] = inverted ? 255 - value : value
            }
            bytes = values
        }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: region.width, height: region.height,
                                 bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: region.width,
                                 space: CGColorSpaceCreateDeviceGray(),
                                 bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                 provider: provider, decode: nil, shouldInterpolate: true,
                                 intent: .defaultIntent) else { throw RasterError.adjustmentFailed }
        cache.setObject(image, forKey: key, cost: count)
        return image
    }
}
