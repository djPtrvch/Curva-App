import Foundation
import CoreGraphics

enum RasterSelectionTool: String {
    case lasso = "Lasso"
    case wand = "Magic Wand"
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
        case .wand(let region): return region.width == width && region.height == height ? region : nil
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

    var isValid: Bool {
        guard (1...Self.maximumDimension).contains(width), (1...Self.maximumDimension).contains(height) else {
            return false
        }
        return bits.count == (width * height + 7) / 8 && bits.contains { $0 != 0 }
    }

    static func rasterizing(_ lasso: RasterLasso, width: Int, height: Int) -> Self? {
        guard (1...maximumDimension).contains(width), (1...maximumDimension).contains(height) else { return nil }
        let count = width * height
        var coverage = [UInt8](repeating: 0, count: count)
        let rendered = coverage.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            let frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            context.translateBy(x: 0, y: frame.height)
            context.scaleBy(x: 1, y: -1)
            context.setShouldAntialias(false)
            context.setFillColor(gray: 1, alpha: 1)
            context.addPath(lasso.path(in: frame))
            context.fillPath(using: .evenOdd)
            return true
        }
        guard rendered else { return nil }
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
        guard width == other.width, height == other.height else {
            return mode == .add ? other : self
        }
        let combined = Data(zip(bits, other.bits).map { current, incoming in
            mode == .add ? current | incoming : current & ~incoming
        })
        let region = Self(width: width, height: height, bits: combined)
        return region.isValid ? region : nil
    }

    func contains(pixel: Int) -> Bool {
        bits[pixel / 8] & UInt8(1 << (pixel % 8)) != 0
    }
}
