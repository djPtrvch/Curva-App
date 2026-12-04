import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ForegroundMask {
    static func generate(for image: CGImage) throws -> Data? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil }
        let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        let mask = CIImage(cvPixelBuffer: buffer)
        let gray = CGColorSpaceCreateDeviceGray()
        let data = NSMutableData()
        guard let bitmap = CIContext().createCGImage(mask, from: mask.extent, format: .L8, colorSpace: gray),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw RasterError.adjustmentFailed }
        CGImageDestinationAddImage(destination, bitmap, nil)
        guard CGImageDestinationFinalize(destination) else { throw RasterError.adjustmentFailed }
        return data as Data
    }

    static func bitmap(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw RasterError.adjustmentFailed }
        return image
    }
}
