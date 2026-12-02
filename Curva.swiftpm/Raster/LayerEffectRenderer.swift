import CoreGraphics
import CoreImage
import Foundation

enum LayerEffectRenderer {
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    static func expanded(_ bounds: CGRect, effects: LayerEffects) -> CGRect {
        guard !bounds.isNull else { return bounds }
        let blurMargin = CGFloat(effects.blur) * 3 + 2
        let foreground = bounds.insetBy(dx: -blurMargin, dy: -blurMargin)
        guard let shadow = effects.shadow, shadow.opacity > 0 else { return foreground }
        let shadowMargin = CGFloat(shadow.blur) * 3 + 2
        return foreground.union(foreground.insetBy(dx: -shadowMargin, dy: -shadowMargin)
            .offsetBy(dx: CGFloat(shadow.x), dy: CGFloat(shadow.y)))
    }

    static func render(
        _ effects: LayerEffects, bounds: CGRect, destination: CGContext, draw: (CGContext) throws -> Void
    ) throws -> (image: CGImage, rect: CGRect)? {
        let spread = expanded(bounds, effects: effects)
        let clip = destination.boundingBoxOfClipPath
        let halo = effectHalo(effects)
        let expandedClip = clip.insetBy(dx: -halo, dy: -halo)
        let region = spread.intersection(expandedClip).integral
        guard !region.isNull, region.width > 0, region.height > 0 else { return nil }

        let scale = rasterScale(for: region, transform: destination.ctm)
        guard scale.isFinite, scale > 0 else { return nil }
        let width = max(1, Int(ceil(region.width * scale)))
        let height = max(1, Int(ceil(region.height * scale)))
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let bitmap: CGContext = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: SceneRenderer.colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        let sx = CGFloat(width) / region.width
        let sy = CGFloat(height) / region.height
        let extent = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        bitmap.clear(extent)
        bitmap.interpolationQuality = CGInterpolationQuality.high
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: sx, y: -sy)
        bitmap.translateBy(x: -region.minX, y: -region.minY)
        try draw(bitmap)
        guard let source = bitmap.makeImage() else { return nil }

        var foreground = CIImage(cgImage: source)
        if effects.blur > 0 {
            foreground = foreground.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: effects.blur * Double(scale)])
                .cropped(to: extent)
        }
        if let shadow = effects.shadow, shadow.opacity > 0 {
            let rgba = shadow.color
            let color = CIColor(red: CGFloat(rgba.red), green: CGFloat(rgba.green),
                                blue: CGFloat(rgba.blue), alpha: CGFloat(rgba.alpha * shadow.opacity))
            var background = CIImage(color: color).cropped(to: extent)
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: foreground])
            if shadow.blur > 0 {
                background = background.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: shadow.blur * Double(scale)])
            }
            background = background.transformed(by: CGAffineTransform(
                translationX: CGFloat(shadow.x) * sx, y: -CGFloat(shadow.y) * sy
            ))
            foreground = foreground.composited(over: background)
        }
        guard let image = ciContext.createCGImage(foreground, from: extent, format: .RGBA8,
                                                 colorSpace: SceneRenderer.colorSpace) else { return nil }
        return (image, region)
    }

    private static func effectHalo(_ effects: LayerEffects) -> CGFloat {
        let foregroundBlur: CGFloat = CGFloat(effects.blur)
        let shadowBlur: CGFloat = CGFloat(effects.shadow?.blur ?? 0)
        let offsetX: CGFloat = abs(CGFloat(effects.shadow?.x ?? 0))
        let offsetY: CGFloat = abs(CGFloat(effects.shadow?.y ?? 0))
        let blurPadding: CGFloat = (foregroundBlur + shadowBlur) * 3
        let offsetPadding: CGFloat = offsetX + offsetY
        return blurPadding + offsetPadding + 8
    }

    private static func rasterScale(for region: CGRect, transform: CGAffineTransform) -> CGFloat {
        let screenX: CGFloat = vectorLength(x: transform.a, y: transform.b)
        let screenY: CGFloat = vectorLength(x: transform.c, y: transform.d)
        let destinationScale: CGFloat = max(screenX, screenY)
        let widthLimit: CGFloat = 4_096 / region.width
        let heightLimit: CGFloat = 4_096 / region.height
        let area: CGFloat = region.width * region.height
        let pixelRatio: CGFloat = 8_000_000 / area
        let areaLimit: CGFloat = pixelRatio.squareRoot()
        let dimensionLimit: CGFloat = min(widthLimit, heightLimit)
        return min(destinationScale, min(dimensionLimit, areaLimit))
    }

    private static func vectorLength(x: CGFloat, y: CGFloat) -> CGFloat {
        let squaredX: CGFloat = x * x
        let squaredY: CGFloat = y * y
        return (squaredX + squaredY).squareRoot()
    }

}
