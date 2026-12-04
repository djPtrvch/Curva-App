import CoreGraphics
import CoreVideo
import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ForegroundMask {
    private static let context = CIContext()
    static func generate(for image: CGImage, key: String? = nil) throws -> Data? {
        guard let region = try selection(for: image, seed: nil, key: key) else { return nil }
        let bitmap = try RasterWandRenderer.image(for: region, inverted: false)
        guard let png = encode(bitmap) else { throw MaskError.encoding }
        return png
    }

    private static let observations: NSCache<NSString, VNInstanceMaskObservation> = {
        let cache = NSCache<NSString, VNInstanceMaskObservation>()
        cache.countLimit = 2
        return cache
    }()

    static func selection(for image: CGImage, seed: PathPoint?, key: String?) throws -> RasterWandRegion? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let observation: VNInstanceMaskObservation
        if let key, let cached = observations.object(forKey: key as NSString) {
            observation = cached
        } else {
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            guard let found = request.results?.first else { return nil }
            observation = found
            if let key { observations.setObject(found, forKey: key as NSString) }
        }
        try Task.checkCancellation()
        var instances = observation.allInstances
        if let seed {
            let labels = observation.instanceMask
            guard CVPixelBufferGetPixelFormatType(labels) == kCVPixelFormatType_OneComponent8,
                  CVPixelBufferLockBaseAddress(labels, .readOnly) == kCVReturnSuccess else { throw MaskError.pixels }
            defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
            guard let raw = CVPixelBufferGetBaseAddress(labels) else { throw MaskError.pixels }
            let w = CVPixelBufferGetWidth(labels), h = CVPixelBufferGetHeight(labels)
            let label = instanceLabel(at: seed, width: w, height: h,
                                      stride: CVPixelBufferGetBytesPerRow(labels),
                                      bytes: UnsafeRawPointer(raw))
            guard label > 0, instances.contains(label) else { return nil }
            instances = IndexSet(integer: label)
        }
        guard !instances.isEmpty else { return nil }
        let buffer = try observation.generateScaledMaskForImage(forInstances: instances, from: handler)
        try Task.checkCancellation()
        return try visionRegion(buffer, original: image)
    }

    static func instanceLabel(at seed: PathPoint, width: Int, height: Int, stride: Int,
                              bytes: UnsafeRawPointer) -> Int {
        let x = min(width - 1, max(0, Int(seed.x * Double(width))))
        let y = min(height - 1, max(0, Int(seed.y * Double(height))))
        return Int(bytes.assumingMemoryBound(to: UInt8.self)[y * stride + x])
    }

    private enum MaskError: LocalizedError {
        case pixels, encoding

        var errorDescription: String? {
            switch self {
            case .pixels: return "Could not read the foreground mask from Vision."
            case .encoding: return "Could not save the foreground mask as PNG."
            }
        }
    }

    private static func encode(_ bitmap: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, bitmap, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func visionRegion(_ buffer: CVPixelBuffer, original: CGImage) throws -> RasterWandRegion {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw MaskError.pixels }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw MaskError.pixels }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var bytes = Data()
        bytes.reserveCapacity(width * height)
        for y in 0..<height {
            let row = base.advanced(by: y * stride)
            switch format {
            case kCVPixelFormatType_OneComponent8:
                bytes.append(row.assumingMemoryBound(to: UInt8.self), count: width)
            case kCVPixelFormatType_OneComponent32Float:
                let samples = row.assumingMemoryBound(to: Float.self)
                for x in 0..<width {
                    let alpha = samples[x].isFinite ? min(1, max(0, samples[x])) : 0
                    bytes.append(UInt8((alpha * 255).rounded()))
                }
            default: throw MaskError.pixels
            }
        }
        if original.width == width, original.height == height,
           let space = CGColorSpace(name: CGColorSpace.sRGB),
           let guide = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: width * 4, space: space,
                                 bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
           let pixels = guide.data {
            guide.draw(original, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            let rgba = UnsafeBufferPointer(start: pixels.assumingMemoryBound(to: UInt8.self), count: width * height * 4)
            bytes = withExtendedLifetime(guide) { EdgeMatting.refine(bytes, rgba: rgba, width: width, height: height) }
        }
        try Task.checkCancellation()
        return RasterWandRegion(width: width, height: height, bits: Data(), alpha: bytes)
    }

    private static let cache = NSCache<NSData, NSCache<NSNumber, CGImage>>()

    static func bitmap(_ data: Data, inset: Int) throws -> CGImage {
        let key = data as NSData
        let radius = NSNumber(value: inset)
        let variants = cache.object(forKey: key) ?? NSCache<NSNumber, CGImage>()
        if let cached = variants.object(forKey: radius) { return cached }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw RasterError.adjustmentFailed }
        let output: CGImage
        if inset == 0 {
            output = image
        } else {
            let input = CIImage(cgImage: image)
            let filtered = input.clampedToExtent().applyingFilter(
                inset > 0 ? "CIMorphologyMinimum" : "CIMorphologyMaximum",
                parameters: [kCIInputRadiusKey: abs(inset)])
            guard let refined = context.createCGImage(filtered, from: input.extent,
                format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else { throw RasterError.adjustmentFailed }
            output = refined
        }
        variants.countLimit = 2
        variants.setObject(output, forKey: radius)
        cache.countLimit = 3
        cache.setObject(variants, forKey: key)
        return output
    }
}
