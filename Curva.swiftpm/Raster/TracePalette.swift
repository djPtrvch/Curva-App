import Foundation

struct TraceFill: Sendable {
    let path: VectorPath
    let color: RGBA
}

enum TracePalette {
    private struct Bin {
        var count = 0, interior = 0
        var red = 0, green = 0, blue = 0
        var rgb: [Int] { [red / count, green / count, blue / count] }
    }

    private static func distance(_ a: [Int], _ b: [Int]) -> Int {
        let r = a[0]-b[0], g = a[1]-b[1], blue = a[2]-b[2]
        return r*r + g*g + blue*blue
    }

    static func fills(_ rgba: [UInt8], width: Int, height: Int) throws -> [TraceFill] {
        let count = width * height
        var bins = [Bin](repeating: Bin(), count: 4096)
        var keys = [Int16](repeating: -1, count: count)
        var border = 0, whiteBorder = 0, hasTransparency = false
        for y in 0..<height {
            try Task.checkCancellation()
            for x in 0..<width {
                let p = y*width+x, i = p*4, alpha = Int(rgba[i+3])
                guard alpha >= 128 else { hasTransparency = true; continue }
                let r = min(255, Int(rgba[i])*255/alpha)
                let g = min(255, Int(rgba[i+1])*255/alpha)
                let b = min(255, Int(rgba[i+2])*255/alpha)
                let key = (r >> 4)*256 + (g >> 4)*16 + (b >> 4)
                keys[p] = Int16(key)
                bins[key].count += 1
                bins[key].red += r
                bins[key].green += g
                bins[key].blue += b
                if x > 0, y > 0, keys[p-1] == keys[p], keys[p-width] == keys[p] {
                    bins[key].interior += 1
                }
                if x == 0 || y == 0 || x == width-1 || y == height-1 {
                    border += 1
                    if min(r,g,b) >= 245 { whiteBorder += 1 }
                }
            }
        }

        let ranked = bins.indices.filter { bins[$0].count > 0 }.sorted {
            if bins[$0].interior != bins[$1].interior { return bins[$0].interior > bins[$1].interior }
            if bins[$0].count != bins[$1].count { return bins[$0].count > bins[$1].count }
            return $0 < $1
        }
        var palette: [[Int]] = []
        for key in ranked {
            let bin = bins[key]
            if !palette.isEmpty && bin.interior == 0 && bin.count < max(4,count/500) { continue }
            let rgb = bin.rgb
            if palette.allSatisfy({ distance($0,rgb) > 24*24 }) { palette.append(rgb) }
            if palette.count == 8 { break }
        }
        guard !palette.isEmpty else { throw ImageTrace.Failure.empty }
        var labels = [Int](repeating: 0, count: bins.count)
        for key in ranked {
            let rgb = bins[key].rgb
            labels[key] = palette.indices.min { distance(palette[$0],rgb) < distance(palette[$1],rgb) } ?? 0
        }
        var masks = palette.map { _ in Data(count: (count+7)/8) }
        for y in 0..<height {
            try Task.checkCancellation()
            for x in 0..<width {
                let p = y*width+x, key = Int(keys[p])
                if key >= 0 { masks[labels[key]][p/8] |= UInt8(1 << (p%8)) }
            }
        }
        let omitPaper = !hasTransparency && whiteBorder*2 > border
        var result: [TraceFill] = []
        for (index,rgb) in palette.enumerated() {
            if omitPaper && rgb.allSatisfy({ $0 >= 245 }) { continue }
            let path = try ImageTrace.contour(masks[index], width: width, height: height)
            let color = RGBA(red: Double(rgb[0])/255, green: Double(rgb[1])/255,
                             blue: Double(rgb[2])/255, alpha: 1)
            result.append(TraceFill(path: path, color: color))
        }
        guard !result.isEmpty else { throw ImageTrace.Failure.empty }
        return result
    }
}
