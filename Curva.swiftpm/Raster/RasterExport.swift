import CoreGraphics
import Foundation
import ImageIO

struct RasterExportOptions: Equatable, Sendable {
    var format: RasterFormat = .png
    var scale = 1.0
    var transparent = true
    var background: ObjectColor = .white

    func dimensions(of artboard: Artboard) throws -> (width: Int, height: Int) {
        let width = (Double(artboard.width) * scale).rounded()
        let height = (Double(artboard.height) * scale).rounded()
        guard width >= 1, height >= 1, width <= 16_384, height <= 16_384,
              width * height <= 40_000_000 else { throw RasterError.exportTooLarge }
        return (Int(width), Int(height))
    }
}

extension RasterIO {
    static func export(
        _ artboard: Artboard, from assetFolder: URL, options: RasterExportOptions, name: String
    ) throws -> URL {
        let size = try options.dimensions(of: artboard)
        let alpha = options.format == .png && options.transparent
        guard let context = CGContext(
            data: nil, width: size.width, height: size.height,
            bitsPerComponent: 8, bytesPerRow: size.width * 4, space: SceneRenderer.colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                | (alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
        ) else { throw RasterError.encodingFailed }

        context.clear(CGRect(x: 0, y: 0, width: CGFloat(size.width), height: CGFloat(size.height)))
        context.translateBy(x: 0, y: CGFloat(size.height))
        context.scaleBy(x: CGFloat(size.width) / CGFloat(artboard.width), y: -CGFloat(size.height) / CGFloat(artboard.height))
        try SceneRenderer.draw(artboard, in: context, background: alpha ? nil : options.background) { reference in
            try autoreleasepool {
                try image(at: assetFolder.appendingPathComponent(reference.filename), reference: reference, preview: false)
            }
        }

        guard let result = context.makeImage() else { throw RasterError.encodingFailed }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("CurvaEx-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let denied = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let safe = name.components(separatedBy: denied).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = safe.isEmpty || safe.hasPrefix(".") || safe.utf8.count > 200 ? "Artwork" : safe
        let url = folder.appendingPathComponent(stem + "." + options.format.fileExtension)
        do {
            guard let writer = CGImageDestinationCreateWithURL(
                url as CFURL, options.format.contentType.identifier as CFString, 1, nil
            ) else { throw RasterError.encodingFailed }
            let properties: CFDictionary? = options.format == .jpeg
                ? [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
                : nil
            CGImageDestinationAddImage(writer, result, properties)
            guard CGImageDestinationFinalize(writer) else { throw RasterError.encodingFailed }
            return url
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }
}
