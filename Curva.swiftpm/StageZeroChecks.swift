import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

struct ProbeResult: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let passed: Bool
    let detail: String

    init(_ name: String, _ passed: Bool, _ detail: String) {
        self.name = name
        self.passed = passed
        self.detail = detail
    }

    var summary: String {
        "\(passed ? "PASS" : "FAIL") · \(name): \(detail)"
    }
}

enum StageZeroChecks {
    static var swiftInfo: String {
        #if compiler(>=6.2)
        let compiler = "≥ 6.2"
        #elseif compiler(>=6.0)
        let compiler = "≥ 6.0, < 6.2"
        #else
        let compiler = "< 6.0"
        #endif

        #if swift(>=6.0)
        let language = "6+"
        #else
        let language = "5.x"
        #endif

        return "Compiler \(compiler) · Swift language \(language)"
    }

    static func run() -> (results: [ProbeResult], png: Data?) {
        let png = makePNG()
        return ([
            booleans(),
            imageFilter(),
            pngRoundTrip(png),
            glyphOutline(),
            pdfRoundTrip(),
            localWrite()
        ], png)
    }

    private static func booleans() -> ProbeResult {
        let a = CGPath(rect: CGRect(x: 0, y: 0, width: 20, height: 20), transform: nil)
        let b = CGPath(rect: CGRect(x: 10, y: 0, width: 20, height: 20), transform: nil)
        let samples = [5, 15, 25].map { CGPoint(x: CGFloat($0), y: 10) }
        let operations: [(String, CGPath, [Bool])] = [
            ("Union", a.union(b, using: .winding), [true, true, true]),
            ("Intersection", a.intersection(b, using: .winding), [false, true, false]),
            ("Subtract", a.subtracting(b, using: .winding), [true, false, false]),
            ("XOR", a.symmetricDifference(b, using: .winding), [true, false, true])
        ]
        var failures: [String] = operations.compactMap { operation in
            let (name, path, expected) = operation
            return samples.map { path.contains($0, using: .winding) } == expected ? nil : name
        }

        let hole = CGPath(rect: CGRect(x: 5, y: 5, width: 10, height: 10), transform: nil)
        let ring = a.subtracting(hole, using: .winding)
        if ring.contains(CGPoint(x: 10, y: 10), using: .winding) ||
            !ring.contains(CGPoint(x: 2, y: 2), using: .winding) {
            failures.append("Subtract inner rectangle")
        }

        let bow = CGMutablePath()
        bow.move(to: CGPoint(x: 0, y: 0))
        bow.addLine(to: CGPoint(x: 20, y: 20))
        bow.addLine(to: CGPoint(x: 0, y: 20))
        bow.addLine(to: CGPoint(x: 20, y: 0))
        bow.closeSubpath()
        let normalized = bow.normalized(using: .evenOdd)
        let crossingSamples = [CGPoint(x: 10, y: 3), CGPoint(x: 10, y: 17), CGPoint(x: 2, y: 10)]
        if crossingSamples.map({ normalized.contains($0, using: .evenOdd) }) != [true, true, false] {
            failures.append("Normalize self-intersection")
        }

        let detail = failures.isEmpty
            ? "Four operations, a hole and a self-intersection matched sample points."
            : failures.joined(separator: ", ")
        return ProbeResult("Core Graphics booleans", failures.isEmpty, detail)
    }

    private static func imageFilter() -> ProbeResult {
        let bounds = CGRect(x: 0, y: 0, width: 2, height: 2)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: bounds)
        let reversed = white.applyingFilter("CIColorInvert")
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CIContext()
        pixel.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            guard let address = bytes.baseAddress else { return }
            context.render(
                reversed,
                toBitmap: address,
                rowBytes: 4,
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                format: .RGBA8,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
            )
        }
        return ProbeResult("Core Image", pixel == [0, 0, 0, 255], "Inverted white pixel: \(pixel).")
    }

    private static func makePNG() -> Data? {
        guard let context = makeRGBAContext(width: 2, height: 1) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: 2, height: 1))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = NSMutableData()
        guard
            let image = context.makeImage(),
            let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func pngRoundTrip(_ data: Data?) -> ProbeResult {
        guard
            let data,
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            image.width == 2, image.height == 1,
            let context = makeRGBAContext(width: 2, height: 1),
            let bytes = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return ProbeResult("Image I/O PNG", false, "Could not encode or decode the test PNG.") }

        let bounds = CGRect(x: 0, y: 0, width: 2, height: 1)
        context.clear(bounds)
        context.setBlendMode(.copy)
        context.draw(image, in: bounds)
        let alpha = [bytes[3], bytes[7]]
        return ProbeResult("Image I/O PNG", alpha == [255, 0], "Two decoded alpha values: \(alpha).")
    }

    private static func makeRGBAContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func glyphOutline() -> ProbeResult {
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        var character: UniChar = 65
        var glyph: CGGlyph = 0
        let mapped = CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
        let outline = CTFontCreatePathForGlyph(font, glyph, nil)
        let passed = mapped && outline.map { !$0.isEmpty } == true
        return ProbeResult("Core Text outline", passed, passed ? "Glyph A has a drawable outline." : "Glyph outline unavailable.")
    }

    private static func pdfRoundTrip() -> ProbeResult {
        let data = NSMutableData()
        var pageBox = CGRect(x: 0, y: 0, width: 120, height: 80)
        guard
            let consumer = CGDataConsumer(data: data as CFMutableData),
            let context = CGContext(consumer: consumer, mediaBox: &pageBox, nil)
        else { return ProbeResult("Core Graphics PDF", false, "Could not create PDF context.") }

        context.beginPDFPage(nil)
        context.move(to: CGPoint(x: 10, y: 10))
        context.addLine(to: CGPoint(x: 90, y: 70))
        context.strokePath()
        context.endPDFPage()
        context.closePDF()

        guard
            let provider = CGDataProvider(data: data as CFData),
            let document = CGPDFDocument(provider),
            let page = document.page(at: 1)
        else { return ProbeResult("Core Graphics PDF", false, "Could not reopen the PDF.") }

        let bounds = page.getBoxRect(.mediaBox)
        let passed = document.numberOfPages == 1 && bounds == pageBox
        return ProbeResult("Core Graphics PDF", passed, "\(document.numberOfPages) page, \(bounds.width) × \(bounds.height) pt.")
    }

    private static func localWrite() -> ProbeResult {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("CurvaProbe-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? fileManager.removeItem(at: folder) }
            let url = folder.appendingPathComponent("probe.txt")
            try Data("first".utf8).write(to: url, options: .atomic)
            let expected = Data("second".utf8)
            try expected.write(to: url, options: .atomic)
            let passed = try Data(contentsOf: url) == expected
            return ProbeResult("Local atomic write", passed, "Read back the test file after replacement.")
        } catch {
            return ProbeResult("Local atomic write", false, error.localizedDescription)
        }
    }

    static func inspectPNG(at url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
            let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
            let height = properties[kCGImagePropertyPixelHeight as String] as? Int
        else { return "FAIL · Import could not read PNG dimensions." }
        return "PASS · Imported PNG \(width) × \(height) px"
    }

    static func foreground(in bytes: Data) -> ProbeResult {
        guard
            let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024
            ] as CFDictionary)
        else { return ProbeResult("Vision foreground", false, "Could not read the selected image.") }

        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: thumbnail, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
                return ProbeResult("Vision foreground", false, "No foreground instance found. Try a clear subject.")
            }
            _ = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler
            )
            return ProbeResult("Vision foreground", true, "Mask generated for \(observation.allInstances.count) instance(s).")
        } catch {
            return ProbeResult("Vision foreground", false, error.localizedDescription)
        }
    }
}
