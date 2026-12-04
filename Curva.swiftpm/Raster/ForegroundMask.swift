import CoreGraphics
import CoreVideo
import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ForegroundMask {
    private static let context = CIContext()
    static func generate(for image: CGImage) throws -> Data? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil }
        let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        let mask = CIImage(cvPixelBuffer: buffer)
        let refined = refine(mask, using: CIImage(cgImage: image))
        let gray = CGColorSpaceCreateDeviceGray()
        if let bitmap = context.createCGImage(refined, from: mask.extent, format: .L8,
                                               colorSpace: gray, deferred: false),
           let png = encode(bitmap) {
            return png
        }
        let bitmap = try visionBitmap(buffer)
        guard let png = encode(bitmap) else { throw MaskError.encoding }
        return png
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

    private static func visionBitmap(_ buffer: CVPixelBuffer) throws -> CGImage {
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
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw MaskError.pixels }
        return image
    }

    private static func refine(_ mask: CIImage, using original: CIImage) -> CIImage {
        // Vision and the guide both use the oriented source pixel grid.
        guard original.extent == mask.extent else { return mask }
        let radius = min(5, max(2, max(mask.extent.width, mask.extent.height) / 800))
        let guided = mask.applyingFilter("CIGuidedFilter", parameters: [
            "inputGuideImage": original,
            kCIInputRadiusKey: radius,
            "inputEpsilon": 0.001
        ]).cropped(to: mask.extent)

        // Reduce weak background coverage, retaining a continuous transition.
        // f(x) = 0.8x + 0.2(3x² - 2x³) preserves solid black and white.
        let curve = CIVector(x: 0, y: 0.8, z: 0.6, w: -0.4)
        return guided.applyingFilter("CIColorPolynomial", parameters: [
            "inputRedCoefficients": curve, "inputGreenCoefficients": curve,
            "inputBlueCoefficients": curve
        ])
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
