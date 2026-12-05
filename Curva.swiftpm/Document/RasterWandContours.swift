import Foundation
import CoreGraphics

extension RasterWandRegion {
    // Clockwise edges around selected pixels. At a shared diagonal corner, follow the
    // right turn so disconnected regions retain separate closed paths.
    func closedContours() -> (moving: CGPath, small: CGPath) {
        let moving = CGMutablePath()
        let small = CGMutablePath()
        guard isValid else { return (moving, small) }
        if max(width, height) > Self.maximumDimension {
            let scale = Double(Self.maximumDimension) / Double(max(width, height))
            let w = max(1, Int((Double(width) * scale).rounded()))
            let h = max(1, Int((Double(height) * scale).rounded()))
            var preview = Data(count: w*h)
            for y in 0..<h {
                for x in 0..<w { preview[y*w+x] = coverage(y * height / h * width + x * width / w) }
            }
            return Self(width: w, height: h, bits: Data(), alpha: preview).closedContours()
        }
        forEachPixelContour { points, perimeter in
            let target = perimeter > 8 ? moving : small
            target.move(to: points[0])
            for point in points.dropFirst() { target.addLine(to: point) }
            target.closeSubpath()
        }
        return (moving, small)
    }

    func forEachPixelContour(_ visit: ([CGPoint], Int) throws -> Void) rethrows {
        let stride = width + 1
        let steps = [1, stride, -1, -stride]
        var edges = [UInt8](repeating: 0, count: stride * (height + 1))
        for y in 0..<height {
            for x in 0..<width {
                let pixel = y * width + x
                guard contains(pixel: pixel) else { continue }
                let corner = y * stride + x
                if y == 0 || !contains(pixel: pixel - width) { edges[corner] |= 1 }
                if x + 1 == width || !contains(pixel: pixel + 1) { edges[corner + 1] |= 2 }
                if y + 1 == height || !contains(pixel: pixel + width) { edges[corner + stride + 1] |= 4 }
                if x == 0 || !contains(pixel: pixel - 1) { edges[corner + stride] |= 8 }
            }
        }

        func position(_ vertex: Int) -> CGPoint {
            CGPoint(x: CGFloat(vertex % stride) / CGFloat(width),
                    y: CGFloat(vertex / stride) / CGFloat(height))
        }
        for start in edges.indices {
            while edges[start] != 0 {
                var vertex = start
                var direction = edges[start].trailingZeroBitCount
                var path = [start]
                var perimeter = 0
                repeat {
                    edges[vertex] &= ~(UInt8(1) << direction)
                    vertex += steps[direction]
                    perimeter += 1
                    if vertex == start { break }
                    let right = (direction + 1) % 4
                    let left = (direction + 3) % 4
                    let choices = [right, direction, left]
                    guard let next = choices.first(where: { edges[vertex] & (UInt8(1) << $0) != 0 }) else {
                        break
                    }
                    if next != direction { path.append(vertex) }
                    direction = next
                } while true

                guard vertex == start, path.count >= 3 else { continue }
                try visit(path.map(position), perimeter)
            }
        }
    }
}
