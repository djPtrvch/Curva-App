import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ForegroundMask {
    private static let context = CIContext()
    static func generate(for image: CGImage, personOnly: Bool) throws -> Data? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let result: VNInstanceMaskObservation?
        if personOnly {
            let request = VNGeneratePersonInstanceMaskRequest()
            try handler.perform([request])
            result = request.results?.first
        } else {
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            result = request.results?.first
        }
        guard let observation = result, !observation.allInstances.isEmpty else { return nil }
        let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        let mask = CIImage(cvPixelBuffer: buffer)
        let gray = CGColorSpaceCreateDeviceGray()
        let data = NSMutableData()
        guard let bitmap = context.createCGImage(mask, from: mask.extent, format: .L8, colorSpace: gray),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw RasterError.adjustmentFailed }
        CGImageDestinationAddImage(destination, bitmap, nil)
        guard CGImageDestinationFinalize(destination) else { throw RasterError.adjustmentFailed }
        return data as Data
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
