import Foundation
import CoreGraphics

enum RasterSelectionTool: String {
    case lasso = "Lasso"
    case wand = "Magic Wand"
    case smart = "Smart Selection"
}

enum RasterSelectionMode: Equatable, Sendable {
    case replace, add, subtract
}

enum RasterSelectionRegion: Equatable, Sendable {
    case lasso(RasterLasso)
    case wand(RasterWandRegion)

    func rasterized(width: Int, height: Int) -> RasterWandRegion? {
        switch self {
        case .lasso(let lasso): return RasterWandRegion.rasterizing(lasso, width: width, height: height)
        case .wand(let region): return region
        }
    }

    static func applying(_ incoming: RasterWandRegion, to previous: Self?, mode: RasterSelectionMode) -> Self? {
        guard mode != .replace else { return .wand(incoming) }
        guard let existing = previous?.rasterized(width: incoming.width, height: incoming.height) else {
            return mode == .subtract ? previous : .wand(incoming)
        }
        return existing.combining(incoming, mode: mode).map(Self.wand)
    }
}

struct RasterWandRegion: Codable, Equatable, Sendable {
    static let maximumDimension = 1_024
    var id = UUID()
    let width: Int
    let height: Int
    let bits: Data
    var alpha: Data? = nil

    func coverage(_ i: Int) -> UInt8 {
        if let alpha { return alpha[i] }
        return bits[i / 8] & UInt8(1 << (i % 8)) == 0 ? 0 : 255
    }

    var isValid: Bool {
        if let alpha {
            return width > 0 && height > 0 && width <= 32_000_000 / height && alpha.count == width * height
        }
        guard (1...Self.maximumDimension).contains(width), (1...Self.maximumDimension).contains(height) else {
            return false
        }
        return bits.count == (width * height + 7) / 8 && bits.contains { $0 != 0 }
    }

    static func rasterizing(_ lasso: RasterLasso, width: Int, height: Int) -> Self? {
        guard width > 0, height > 0, width <= 32_000_000 / height else { return nil }
        let count = width * height
        var coverage = [UInt8](repeating: 0, count: count)
        let rendered = coverage.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            let frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            context.translateBy(x: 0, y: frame.height)
            context.scaleBy(x: 1, y: -1)
            context.setShouldAntialias(width > maximumDimension || height > maximumDimension)
            context.setFillColor(gray: 1, alpha: 1)
            context.addPath(lasso.path(in: frame))
            context.fillPath(using: .evenOdd)
            return true
        }
        guard rendered else { return nil }
        if max(width, height) > maximumDimension {
            return Self(width: width, height: height, bits: Data(), alpha: Data(coverage))
        }
        var flags = [UInt8](repeating: 0, count: (count + 7) / 8)
        for index in coverage.indices where coverage[index] != 0 {
            flags[index / 8] |= UInt8(1 << (index % 8))
        }
        let region = Self(width: width, height: height, bits: Data(flags))
        return region.isValid ? region : nil
    }

    func inverted(inside crop: RasterCrop) -> Self? {
        guard isValid else { return nil }
        let left = Int(crop.left * Double(width))
        let top = Int(crop.top * Double(height))
        let right = min(width, Int(ceil((1 - crop.right) * Double(width))))
        let bottom = min(height, Int(ceil((1 - crop.bottom) * Double(height))))
        guard left < right, top < bottom else { return nil }
        if let alpha {
            var output = Data(count: width * height)
            for y in top..<bottom {
                for x in left..<right {
                    let i = y * width + x
                    output[i] = 255 - alpha[i]
                }
            }
            return output.contains(where: { $0 > 0 }) ? Self(width: width, height: height, bits: Data(), alpha: output) : nil
        }
        var result = [UInt8](repeating: 0, count: bits.count)
        for row in top..<bottom {
            for column in left..<right {
                let pixel = row * width + column
                if !contains(pixel: pixel) { result[pixel / 8] |= UInt8(1 << (pixel % 8)) }
            }
        }
        let inverted = Self(width: width, height: height, bits: Data(result))
        return inverted.isValid ? inverted : nil
    }

    func combining(_ other: Self, mode: RasterSelectionMode) -> Self? {
        guard mode != .replace else { return other }
        if alpha != nil || other.alpha != nil || width != other.width || height != other.height {
            let w = max(width, other.width)
            let h = max(height, other.height)
            guard w <= 32_000_000 / h else { return self }
            var output = Data(count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    let a = coverage(y * height / h * width + x * width / w)
                    let b = other.coverage(y * other.height / h * other.width + x * other.width / w)
                    output[y*w+x] = mode == .add ? max(a,b) : UInt8((Int(a) * (255 - Int(b)) + 127) / 255)
                }
            }
            return output.contains(where: { $0 > 0 }) ? Self(width: w, height: h, bits: Data(), alpha: output) : nil
        }
        let combined = Data(zip(bits, other.bits).map { current, incoming in
            mode == .add ? current | incoming : current & ~incoming
        })
        let region = Self(width: width, height: height, bits: combined)
        return region.isValid ? region : nil
    }

    func contains(pixel: Int) -> Bool {
        coverage(pixel) >= 128
    }
}
