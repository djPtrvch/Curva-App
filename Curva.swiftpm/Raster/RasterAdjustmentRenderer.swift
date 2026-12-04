import CoreGraphics
import CoreImage
import Foundation

enum RasterAdjustmentRenderer {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let previews: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    static func render(_ source: CGImage, reference: RasterReference) throws -> CGImage {
        guard let settings = reference.adjustments?.renderingSettings, !settings.bypassed, !settings.isNeutral else {
            return source
        }

        let cacheable = max(source.width, source.height) <= 1024
        let controls = ImageAdjustments.Control.allCases.map { String(settings[$0]) }.joined(separator: ",")
        let curves = ImageAdjustments.CurveChannel.allCases.map { channel in
            settings.curve(channel).map { point in "\(point.x),\(point.y)" }.joined(separator: ";")
        }.joined(separator: "|")
        let key = "\(reference.sha256):\(source.width)x\(source.height):\(controls):\(curves)" as NSString
        if cacheable, let cached = previews.object(forKey: key) { return cached }

        var image = CIImage(cgImage: source)
        let extent = image.extent
        let exposure = settings[.exposure]
        if exposure != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": exposure])
        }

        let temperature = settings[.temperature]
        let tint = settings[.tint]
        if temperature != 0 || tint != 0 {
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: CGFloat(6500 + temperature * 35), y: CGFloat(tint)),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }

        let highlights = settings[.highlights]
        let shadows = settings[.shadows]
        if highlights != 0 || shadows != 0 {
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1 + highlights / 100,
                "inputShadowAmount": shadows / 100
            ])
        }

        let brightness = settings[.brightness]
        let contrast = settings[.contrast]
        let saturation = settings[.saturation]
        if brightness != 0 || contrast != 0 || saturation != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: brightness / 200,
                kCIInputContrastKey: 1 + contrast / 100,
                kCIInputSaturationKey: 1 + saturation / 100
            ])
        }

        let vibrance = settings[.vibrance]
        if vibrance != 0 {
            image = image.applyingFilter("CIVibrance", parameters: [kCIInputAmountKey: vibrance / 100])
        }

        let sharpness = settings[.sharpness]
        if sharpness != 0 {
            image = image.clampedToExtent()
                .applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": sharpness / 50])
                .cropped(to: extent)
        }

        image = try AdvancedColorAdjustments.apply(to: image, settings: settings)

        guard let output = context.createCGImage(image, from: extent, format: .RGBA8,
                                                 colorSpace: SceneRenderer.colorSpace) else {
            throw RasterError.adjustmentFailed
        }
        if cacheable { previews.setObject(output, forKey: key, cost: output.bytesPerRow * output.height) }
        return output
    }
}
