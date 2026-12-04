import Foundation

enum EdgeMatting {
    // All buffers use the same top-down, oriented source pixel grid.
    static func refine(_ prior: Data, rgba: UnsafeBufferPointer<UInt8>,
                       width: Int, height: Int) -> Data {
        guard prior.count == width * height, rgba.count == prior.count * 4 else { return prior }
        let radius = min(12, max(3, max(width, height) / 400))
        var result = prior
        prior.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let alpha = raw.bindMemory(to: UInt8.self)
            result.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                for y in 0..<height {
                    if Task.isCancelled { return }
                    let top = max(0, y - radius) * width
                    let bottom = min(height - 1, y + radius) * width
                    for x in 0..<width {
                        let i = y * width + x
                        let dx = Int(alpha[y * width + min(width - 1, x + radius)])
                            - Int(alpha[y * width + max(0, x - radius)])
                        let dy = Int(alpha[bottom + x]) - Int(alpha[top + x])
                        let magnitude = max(abs(dx), abs(dy))
                        guard magnitude >= 32 else { continue }
                        // Follow the local mask normal toward confident samples on each side.
                        var front: Int?
                        var back: Int?
                        for distance in [radius, radius * 2, radius * 3] {
                            let ox = dx * distance / magnitude
                            let oy = dy * distance / magnitude
                            let f = min(height - 1, max(0, y + oy)) * width + min(width - 1, max(0, x + ox))
                            let b = min(height - 1, max(0, y - oy)) * width + min(width - 1, max(0, x - ox))
                            if front == nil && alpha[f] >= 248 { front = f }
                            if back == nil && alpha[b] <= 7 { back = b }
                            if front != nil && back != nil { break }
                        }
                        guard let f = front, let b = back else { continue }
                        func color(_ pixel: Int) -> SIMD3<Float> {
                            let n = 4 * pixel
                            return SIMD3(Float(rgba[n]), Float(rgba[n + 1]), Float(rgba[n + 2]))
                        }
                        let delta = color(f) - color(b)
                        let observed = color(i) - color(b)
                        let energy = (delta * delta).sum()
                        guard energy > 400 else { continue }
                        let estimate = min(1, max(0, (observed * delta).sum() / energy))
                        let residual = observed - estimate * delta
                        let error = (residual * residual).sum()
                        let weight = max(0, 1 - error / 1200) * min(1, (energy - 400) / 1800)
                        let initial = Float(alpha[i])
                        out[i] = UInt8(clamping: Int((initial + weight * (255 * estimate - initial)).rounded()))
                    }
                }
            }
        }
        return result
    }
}
