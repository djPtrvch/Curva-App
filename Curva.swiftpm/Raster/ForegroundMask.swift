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
        let data = NSMutableData()
        guard let bitmap = context.createCGImage(refined, from: mask.extent, format: .L8, colorSpace: gray),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw RasterError.adjustmentFailed }
        CGImageDestinationAddImage(destination, bitmap, nil)
        guard CGImageDestinationFinalize(destination) else { throw RasterError.adjustmentFailed }
        return data as Data
    }

    private static func refine(_ mask: CIImage, using original: CIImage) -> CIImage {
        // Vision and the guide both use the oriented source pixel grid.
        guard original.extent == mask.extent else { return mask }
        let radius = min(5, max(2, max(mask.extent.width, mask.extent.height) / 800))
        let guided = mask.clampedToExtent().applyingFilter("CIGuidedFilter", parameters: [
            "inputGuideImage": original.clampedToExtent(),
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
