import CoreGraphics
import CoreML
import Foundation

enum BackgroundRemovalModel {
    private static let lock = NSLock()
    private static var loaded: MLModel?
    private static let side = 1024

    static func predict(_ image: CGImage) throws -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        try Task.checkCancellation()
        let model: MLModel
        if let loaded { model = loaded } else {
            let url = try BundledModel.locate(in: Bundle.main.resourceURL ?? Bundle.main.bundleURL)
            let config = MLModelConfiguration()
            // The converter validated CPU_ONLY for this particular deformable-convolution graph.
            config.computeUnits = .cpuOnly
            if url.pathExtension == "mlmodelc" {
                model = try MLModel(contentsOf: url, configuration: config)
            } else {
                let fm = FileManager.default
                let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let compiled = caches.appendingPathComponent("Curva-BiRefNetLite-fp16-r1.mlmodelc", isDirectory: true)
                if !fm.fileExists(atPath: compiled.path) {
                    let fresh = try MLModel.compileModel(at: url)
                    try fm.moveItem(at: fresh, to: compiled)
                }
                do { model = try MLModel(contentsOf: compiled, configuration: config) }
                catch {
                    // Core ML caches can outlive an OS upgrade.
                    try fm.removeItem(at: compiled)
                    let fresh = try MLModel.compileModel(at: url)
                    try fm.moveItem(at: fresh, to: compiled)
                    model = try MLModel(contentsOf: compiled, configuration: config)
                }
            }
            loaded = model
        }
        let n = side * side
        var rgba = [UInt8](repeating: 0, count: n * 4)
        try rgba.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let c = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                    bytesPerRow: side*4, space: space,
                                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw RasterError.invalidImage }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side)))
        }
        let input = try MLMultiArray(shape: [1,3,1024,1024], dataType: .float32)
        let mean: [Float] = [0.485,0.456,0.406], deviation: [Float] = [0.229,0.224,0.225]
        let pointer = input.dataPointer.assumingMemoryBound(to: Float.self)
        for channel in 0..<3 {
            for i in 0..<n {
                pointer[channel*n+i] = (Float(rgba[4*i+channel])/255 - mean[channel])/deviation[channel]
            }
        }
        try Task.checkCancellation()
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(multiArray: input)])
        let prediction = try model.prediction(from: features)
        guard let logits = prediction.featureValue(for: "mask_logits")?.multiArrayValue,
              logits.dataType == .float32, logits.shape.map({ $0.intValue }) == [1,1,side,side]
        else { throw RasterError.adjustmentFailed }
        let values = logits.dataPointer.assumingMemoryBound(to: Float.self)
        let row = logits.strides[2].intValue, column = logits.strides[3].intValue
        var mask = Data(count: n)
        var confident = 0
        for y in 0..<side {
            try Task.checkCancellation()
            for x in 0..<side {
                let v = values[y*row+x*column]
                guard v.isFinite else { throw RasterError.adjustmentFailed }
                let alpha = UInt8((255 / (1 + exp(-max(-30, min(30, v))))).rounded())
                mask[y*side+x] = alpha
                if alpha >= 160 { confident += 1 }
            }
        }
        guard confident >= 8 else { return nil }
        return try RasterWandRenderer.image(for: RasterWandRegion(width: side, height: side, bits: Data(), alpha: mask),
                                            inverted: false)
    }
}
