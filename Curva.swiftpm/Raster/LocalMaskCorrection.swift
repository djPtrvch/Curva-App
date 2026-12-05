import Foundation

/// A sparse scribble supplies seeds. Only connected pixels supported by the
/// local color model and image gradients can change the stored coverage.
enum LocalMaskCorrection {
    static func apply(mask: Data, rgba: [UInt8], width: Int, height: Int, stroke: MaskBrushStroke,
                      crop: RasterCrop = RasterCrop()) throws -> Data? {
        guard width > 0, height > 0, mask.count == width*height, rgba.count == 4*mask.count,
              let first = stroke.points.first else { return nil }
        let radius = max(6, Int(stroke.size.rounded()))
        func pixel(_ p: PathPoint) -> SIMD2<Double> {
            SIMD2(min(Double(width-1), max(0, p.x*Double(width))),
                  min(Double(height-1), max(0, p.y*Double(height))))
        }
        func color(_ i: Int) -> SIMD3<Float> {
            let k = 4*i
            return SIMD3(Float(rgba[k]),Float(rgba[k+1]),Float(rgba[k+2]))
        }
        func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
            let d = a-b
            return sqrt((d*d).sum()/3)
        }
        var result = mask
        var changed = false
        func grow(_ at: SIMD2<Double>) throws {
            try Task.checkCancellation()
            let cx = Int(at.x.rounded()), cy = Int(at.y.rounded())
            let x0 = max(Int(crop.left*Double(width)),cx-radius)
            let x1 = min(Int(ceil((1-crop.right)*Double(width)))-1,cx+radius)
            let y0 = max(Int(crop.top*Double(height)),cy-radius)
            let y1 = min(Int(ceil((1-crop.bottom)*Double(height)))-1,cy+radius)
            guard (x0 <= cx && cx <= x1), (y0 <= cy && cy <= y1) else { return }
            let w = x1-x0+1, h = y1-y0+1
            let center = color(cy*width+cx)
            var samples = [SIMD3<Float>]()
            let reach = max(1,min(6,radius/8))
            for dy in [-reach,0,reach] {
                for dx in [-reach,0,reach] {
                    let c = color(max(y0,min(y1,cy+dy))*width + max(x0,min(x1,cx+dx)))
                    if distance(center,c) < 32 { samples.append(c) }
                }
            }
            let prototype = samples.reduce(.zero,+) / Float(samples.count)
            let spread = samples.map { distance(prototype,$0) }.max() ?? 0
            let threshold = max(16,min(48,14+2*spread))
            // A featureless field gives no evidence where the suggested region ends.
            var contrast: Float = 0
            for y in stride(from: y0, through: y1, by: max(1,h/10)) {
                for x in stride(from: x0, through: x1, by: max(1,w/10)) {
                    contrast = max(contrast,distance(prototype,color(y*width+x)))
                }
            }
            guard contrast > threshold+8 else { return }
            var seen = [Bool](repeating: false, count: w*h)
            let seed = (cy-y0)*w+cx-x0
            var queue = [seed]
            seen[seed] = true
            var head = 0
            while head < queue.count {
                if head.isMultiple(of: 2048) { try Task.checkCancellation() }
                let index = queue[head]
                head += 1
                let x = index%w, y = index/w
                let p = (y+y0)*width+x+x0
                let c = color(p)
                func visit(_ next: Int, _ other: Int) {
                    if seen[next] { return }
                    let neighbor = color(other)
                    guard distance(neighbor,prototype) < threshold,
                          distance(c,neighbor) < max(12,threshold*0.75) else { return }
                    seen[next] = true
                    queue.append(next)
                }
                if x > 0 { visit(index-1,p-1) }
                if x+1 < w { visit(index+1,p+1) }
                if y > 0 { visit(index-w,p-width) }
                if y+1 < h { visit(index+w,p+width) }
            }
            // If almost the whole search window is connected, its perimeter
            // would draw the shape of the window instead of an image contour.
            guard queue.count * 4 <= w*h*3 else { return }
            for index in queue {
                let x = index%w, y = index/w
                let p = (y+y0)*width+x+x0
                let c = color(p)
                let mismatch = distance(prototype,c)
                // Fade the search boundary only where a region has no detected edge.
                let extent = Float(max(abs(x+x0-cx),abs(y+y0-cy)))/Float(radius)
                let locality = min(1,max(0,(1-extent)*4))
                let weight = min(1,max(0,(threshold-mismatch)/(threshold*0.4))) * locality
                let coverage = UInt8((255*weight).rounded())
                let value = stroke.mode == .restore ? max(result[p],coverage) : min(result[p],255-coverage)
                if value != result[p] { result[p] = value; changed = true }
            }
        }
        var last = pixel(first)
        try grow(last)
        let spacing = max(2,Double(radius)/3)
        for point in stroke.points.dropFirst() {
            let end = pixel(point)
            let delta = end-last
            let length = hypot(delta.x,delta.y)
            guard length >= spacing else { continue }
            let steps = Int(ceil(length/spacing))
            for i in 1...steps { try grow(last+delta*(Double(i)/Double(steps))) }
            last = end
        }
        if let end = stroke.points.last, last != pixel(end) { try grow(pixel(end)) }
        return changed ? result : nil
    }
}
