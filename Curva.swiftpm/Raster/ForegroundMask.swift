import CoreGraphics
import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum ForegroundMask {
    private static let context = CIContext()
    private static let generated = NSCache<NSString, NSData>()

    static func generate(for image: CGImage, key: String? = nil) throws -> Data? {
        if let key, let cached = generated.object(forKey: key as NSString) { return cached as Data }
        guard let coarse = try BackgroundRemovalModel.predict(image) else { return nil }
        let bytes = try coverage(coarse, width: image.width, height: image.height)
        let pixels = try sourcePixels(image)
        let refined = pixels.withUnsafeBufferPointer {
            EdgeMatting.refine(bytes, rgba: $0, width: image.width, height: image.height)
        }
        try Task.checkCancellation()
        let png = try encode(refined, width: image.width, height: image.height)
        if let key {
            generated.totalCostLimit = 32 * 1024 * 1024
            generated.setObject(png as NSData, forKey: key as NSString, cost: png.count)
        }
        return png
    }

    static func correct(_ object: CanvasObject, stroke: MaskBrushStroke, url: URL) throws -> CanvasObject? {
        guard let reference = object.raster, var mask = reference.layerMask, let png = mask.foregroundPNG else { return nil }
        let image = try RasterIO.image(at: url, reference: reference, preview: false)
        let w = image.width, h = image.height
        let base = try bitmap(png, inset: mask.edgeInset ?? 0)
        let saved = try RasterMaskBrush.render(base: base, strokes: mask.brushStrokes ?? [],
                                               reference: reference, width: w, height: h)
        let prior = try coverage(saved, width: w, height: h)
        let pixels = try sourcePixels(image)
        guard let corrected = try LocalMaskCorrection.apply(mask: prior, rgba: pixels, width: w, height: h,
                                                           stroke: stroke, crop: reference.crop) else { return nil }
        try Task.checkCancellation()
        mask.foregroundPNG = try encode(corrected, width: w, height: h)
        mask.brushStrokes = nil
        mask.edgeInset = nil
        mask.locallyCorrected = true
        var edited = object
        edited.raster?.layerMask = mask
        return edited
    }

    static func sourcePixels(_ image: CGImage) throws -> [UInt8] {
        guard let decoded = RasterSelectionPixels(image: image, maximumDimension: max(image.width, image.height))
        else { throw RasterError.invalidImage }
        return decoded.bytes
    }

    static func coverage(_ image: CGImage, width: Int, height: Int) throws -> Data {
        var data = Data(count: width * height)
        try data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            guard let c = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            else { throw RasterError.adjustmentFailed }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        }
        return data
    }

    static func encode(_ coverage: Data, width: Int, height: Int) throws -> Data {
        let region = RasterWandRegion(width: width, height: height, bits: Data(), alpha: coverage)
        let bitmap = try RasterWandRenderer.image(for: region, inverted: false)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw RasterError.encodingFailed }
        CGImageDestinationAddImage(destination, bitmap, nil)
        guard CGImageDestinationFinalize(destination) else { throw RasterError.encodingFailed }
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
