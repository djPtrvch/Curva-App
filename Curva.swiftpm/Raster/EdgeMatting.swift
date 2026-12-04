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
                        // Average several confident samples: isolated highlights or fabric
                        // texture must not decide where an entire silhouette segment ends.
                        func sample(around pixel: Int, foreground: Bool) -> SIMD3<Float> {
                            let step = max(1, radius / 3)
                            let px = pixel % width, py = pixel / width
                            var sum = SIMD3<Float>.zero
                            var count: Float = 0
                            for sy in -1...1 {
                                for sx in -1...1 {
                                    let q = min(height-1, max(0, py+sy*step)) * width
                                        + min(width-1, max(0, px+sx*step))
                                    if foreground ? alpha[q] >= 248 : alpha[q] <= 7 {
                                        sum += color(q)
                                        count += 1
                                    }
                                }
                            }
                            return sum / max(1, count)
                        }
                        let background = sample(around: b, foreground: false)
                        let delta = sample(around: f, foreground: true) - background
                        let observed = color(i) - background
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
        // Regularize the transition on the source pixel grid. A compact binomial
        // kernel damps isolated teeth; a bounded S-curve keeps solid edges crisp.
        let candidate = result
        candidate.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let values = raw.bindMemory(to: UInt8.self)
            result.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                let step = min(3, max(1, radius / 3))
                for y in 0..<height {
                    if Task.isCancelled { return }
                    let top = max(0, y-step)*width, bottom = min(height-1, y+step)*width
                    for x in 0..<width {
                        let left = max(0, x-step), right = min(width-1, x+step)
                        let mid = y*width
                        func rowSum(_ row: Int) -> Int {
                            Int(values[row+left]) + 2*Int(values[row+x]) + Int(values[row+right])
                        }
                        let sum = rowSum(top) + 2*rowSum(mid) + rowSum(bottom)
                        let center = values[mid+x]
                        if sum == 16*Int(center) { continue }
                        let a = Float(sum) / (16*255)
                        let smooth = a*a*(3-2*a)
                        // Retain narrow strands with continuous coverage along one axis.
                        let diagonal = min(values[top+left], values[bottom+right])
                        let cross = min(values[top+right], values[bottom+left])
                        let along = max(min(values[mid+left], values[mid+right]),
                                        min(values[top+x], values[bottom+x]), diagonal, cross)
                        let strand = a < 0.5 && center > 160 && along > 160
                        let retention: Float = strand ? 0.8 : 0.18
                        let value = retention*Float(center) + (1-retention)*255*smooth
                        out[mid+x] = UInt8(clamping: Int(value.rounded()))
                    }
                }
            }
        }
        return result
    }
}
