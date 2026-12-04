import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct PreparedRaster: Sendable {
    let reference: RasterReference
    let original: Data
}

enum RasterError: LocalizedError {
    case unsupportedFormat, invalidImage, imageTooLarge, exportTooLarge, encodingFailed
    case invalidOriginal, adjustmentFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "Choose a PNG or JPEG image."
        case .invalidImage: "Curva could not decode this image."
        case .imageTooLarge: "This build accepts images up to 32 megapixels and 64 MB."
        case .exportTooLarge: "Choose a smaller export scale. This build exports up to 40 megapixels."
        case .encodingFailed: "Curva could not encode the export."
        case .adjustmentFailed: "Curva could not apply image adjustments."
        case .invalidOriginal: "The original image is missing or damaged."
        }
    }
}

extension RasterFormat {
    var contentType: UTType {
        self == .png ? .png : .jpeg
    }
}

enum RasterIO {
    static let maximumFileBytes = 64 * 1024 * 1024

    static func importFile(_ url: URL) throws -> PreparedRaster {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard length <= maximumFileBytes else { throw RasterError.imageTooLarge }
        return try prepare(Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func prepare(_ data: Data) throws -> PreparedRaster {
        guard data.count <= maximumFileBytes else { throw RasterError.imageTooLarge }
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let identifier = CGImageSourceGetType(source),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
            let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
            let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
            width > 0, height > 0
        else { throw RasterError.invalidImage }

        guard let format = RasterFormat.allCases.first(where: { $0.contentType.identifier == identifier as String }) else {
            throw RasterError.unsupportedFormat
        }
        guard width <= 32_000_000 / height else { throw RasterError.imageTooLarge }
        let orientation = properties[kCGImagePropertyOrientation as String] as? Int ?? 1
        let swap = (5...8).contains(orientation)
        guard orientedImage(source, maxDimension: 512) != nil else { throw RasterError.invalidImage }
        let reference = RasterReference(
            id: UUID(), format: format, width: swap ? height : width, height: swap ? width : height,
            sha256: checksum(data)
        )
        return PreparedRaster(reference: reference, original: data)
    }

    static func checksum(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func image(at url: URL, reference: RasterReference, preview: Bool, previewLimit: Int = 1024) throws -> CGImage {
        let source: CGImageSource?
        if preview {
            source = CGImageSourceCreateWithURL(url as CFURL, nil)
        } else {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  checksum(data) == reference.sha256 else { throw RasterError.invalidOriginal }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        }
        let maxDimension = preview ? previewLimit : max(reference.width, reference.height)
        guard let source, let image = orientedImage(source, maxDimension: maxDimension) else {
            throw RasterError.invalidOriginal
        }
        return image
    }

    private static func orientedImage(_ source: CGImageSource, maxDimension: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}
