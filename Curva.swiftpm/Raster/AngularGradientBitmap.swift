import CoreGraphics
import Foundation

enum AngularGradientBitmap {
    private static let side = 512
    private static let angles: [UInt16] = {
        var indices = Array(repeating: UInt16(0), count: side * side)
        let half = Double(side) / 2
        for row in 0..<side {
            let y = Double(row) + 0.5 - half
            for col in 0..<side {
                let x = Double(col) + 0.5 - half
                let angle = atan2(y, x) / (2 * Double.pi)
                let position = angle < 0 ? angle + 1 : angle
                indices[row * side + col] = UInt16((position * 4096).rounded(.down))
            }
        }
        return indices
    }()

    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    static func image(stops: [GradientStop]) -> CGImage? {
        guard stops.count >= 2 else { return nil }
        let key = stops.map { stop in
            let color = stop.color
            return "\(stop.position):\(color.red):\(color.green):\(color.blue):\(color.alpha)"
        }.joined(separator: "|") as NSString
        if let bitmap = cache.object(forKey: key) { return bitmap }
        var left = 0
        let palette = (0...4096).map { raw -> (UInt8, UInt8, UInt8, UInt8) in
            let t = Double(raw) / 4096
            while left < stops.count - 2 && t > stops[left + 1].position { left += 1 }
            let start = stops[left].color
            let end = stops[left + 1].color
            let startPosition = stops[left].position
            let amount = (t - startPosition) / (stops[left + 1].position - startPosition)
            func lerp(_ a: Double, _ b: Double) -> UInt8 {
                UInt8((max(0, min(1, a + (b - a) * amount)) * 255).rounded())
            }
            return (lerp(start.red * start.alpha, end.red * end.alpha),
                    lerp(start.green * start.alpha, end.green * end.alpha),
                    lerp(start.blue * start.alpha, end.blue * end.alpha),
                    lerp(start.alpha, end.alpha))
        }
        var bytes = Data(count: side * side * 4)
        bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            for (pixel, angle) in angles.enumerated() {
                let color = palette[Int(angle)]
                let index = pixel * 4
                buffer[index] = color.0
                buffer[index + 1] = color.1
                buffer[index + 2] = color.2
                buffer[index + 3] = color.3
            }
        }
        guard let data = CGDataProvider(data: bytes as CFData),
              let bitmap = CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                space: SceneRenderer.colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }
        cache.setObject(bitmap, forKey: key, cost: bytes.count)
        return bitmap
    }
}
