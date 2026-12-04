import CoreGraphics
import Foundation

struct RasterSelectionPixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init?(image: CGImage, maximumDimension: Int = RasterWandRegion.maximumDimension) {
        let scale = min(1, Double(maximumDimension) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let decoded = pixels.withUnsafeMutableBytes { bytes in
            let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: SceneRenderer.colorSpace, bitmapInfo: format) else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard decoded else { return nil }
        self.width = width
        self.height = height
        self.bytes = pixels
    }

    func flood(from seed: PathPoint, tolerance: Int, crop: RasterCrop) -> RasterWandRegion? {
        let left = Int(crop.left * Double(width))
        let right = min(width, Int(ceil((1 - crop.right) * Double(width))))
        let top = Int(crop.top * Double(height))
        let bottom = min(height, Int(ceil((1 - crop.bottom) * Double(height))))
        let x = min(width - 1, Int(seed.x * Double(width)))
        let y = min(height - 1, Int(seed.y * Double(height)))
        guard x >= left, x < right, y >= top, y < bottom else { return nil }

        let seedIndex = y * width + x
        let reference = color(at: seedIndex)
        let limit = tolerance * tolerance * 4
        var tested = [Bool](repeating: false, count: width * height)
        var bits = [UInt8](repeating: 0, count: (width * height + 7) / 8)
        var queue: [Int] = [seedIndex]
        tested[seedIndex] = true

        func visit(_ index: Int) {
            guard !tested[index] else { return }
            tested[index] = true
            let sample = color(at: index)
            let red = sample.x - reference.x
            let green = sample.y - reference.y
            let blue = sample.z - reference.z
            let alpha = sample.w - reference.w
            let difference = red * red + green * green + blue * blue + alpha * alpha
            if difference <= limit { queue.append(index) }
        }

        var head = 0
        while head < queue.count {
            if head.isMultiple(of: 4096), Task.isCancelled { return nil }
            let index = queue[head]
            head += 1
            bits[index / 8] |= UInt8(1 << (index % 8))
            let column = index % width
            let row = index / width
            if column > left { visit(index - 1) }
            if column + 1 < right { visit(index + 1) }
            if row > top { visit(index - width) }
            if row + 1 < bottom { visit(index + width) }
        }
        return RasterWandRegion(width: width, height: height, bits: Data(bits))
    }

    func snap(_ point: PathPoint, radiusX: Double, radiusY: Double) -> PathPoint {
        guard width >= 3, height >= 3 else { return point }
        let x = Int((point.x * Double(width - 1)).rounded())
        let y = Int((point.y * Double(height - 1)).rounded())
        let rx = max(1, min(22, Int(ceil(radiusX * Double(width)))))
        let ry = max(1, min(22, Int(ceil(radiusY * Double(height)))))
        let left = max(1, x - rx)
        let right = min(width - 2, x + rx)
        let top = max(1, y - ry)
        let bottom = min(height - 2, y + ry)
        guard left <= right, top <= bottom else { return point }
        var best = 30.0
        var location = point
        for row in top...bottom {
            for column in left...right {
                let index = row * width + column
                let horizontal = contrast(index - 1, index + 1)
                let vertical = contrast(index - width, index + width)
                let dx = Double(column - x) / Double(rx)
                let dy = Double(row - y) / Double(ry)
                let distance = dx * dx + dy * dy
                guard distance <= 1 else { continue }
                let score = Double(max(horizontal, vertical)) - 55 * distance
                if score > best {
                    best = score
                    location = PathPoint(CGPoint(x: (CGFloat(column) + 0.5) / CGFloat(width),
                                                 y: (CGFloat(row) + 0.5) / CGFloat(height)))
                }
            }
        }
        return location
    }

    private func contrast(_ first: Int, _ second: Int) -> Int {
        let start = first * 4
        let end = second * 4
        let red = abs(Int(bytes[start]) - Int(bytes[end]))
        let green = abs(Int(bytes[start + 1]) - Int(bytes[end + 1]))
        let blue = abs(Int(bytes[start + 2]) - Int(bytes[end + 2]))
        let alpha = abs(Int(bytes[start + 3]) - Int(bytes[end + 3]))
        return max(red, green, blue, alpha)
    }

    private func color(at index: Int) -> SIMD4<Int> {
        let offset = index * 4
        let alpha = Int(bytes[offset + 3])
        guard alpha > 0 else { return .zero }
        let red = Int(bytes[offset]) * 255 / alpha
        let green = Int(bytes[offset + 1]) * 255 / alpha
        let blue = Int(bytes[offset + 2]) * 255 / alpha
        return SIMD4(red, green, blue, alpha)
    }
}
