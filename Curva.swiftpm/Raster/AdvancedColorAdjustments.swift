import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

struct AdjustmentCurve {
    let points: [ImageAdjustments.CurvePoint]
    private let slopes: [Double]

    init(points: [ImageAdjustments.CurvePoint]) {
        self.points = points
        var widths: [Double] = []
        var secants: [Double] = []
        for (left, right) in zip(points, points.dropFirst()) {
            let width: Double = right.x - left.x
            widths.append(width)
            secants.append((right.y - left.y) / width)
        }
        var slopes: [Double] = [secants[0]]
        for index in 1..<secants.count {
            let previous: Double = secants[index - 1]
            let next: Double = secants[index]
            let leftWidth: Double = widths[index - 1]
            let rightWidth: Double = widths[index]
            let leftWeight: Double = 2.0 * rightWidth + leftWidth
            let rightWeight: Double = rightWidth + 2.0 * leftWidth
            var slope: Double = 0
            if previous * next > 0 {
                let denominator: Double = leftWeight / previous + rightWeight / next
                slope = (leftWeight + rightWeight) / denominator
            }
            slopes.append(slope)
        }
        slopes.append(secants[secants.count - 1])
        self.slopes = slopes
    }

    func value(at input: Double) -> Double {
        let clamped = min(1.0, max(0.0, input))
        let upper = points.dropFirst().firstIndex { $0.x >= clamped } ?? (points.count - 1)
        let segment = upper - 1
        let width: Double = points[upper].x - points[segment].x
        let t: Double = (clamped - points[segment].x) / width
        let t2: Double = t * t
        let t3: Double = t2 * t
        let positionWeight: Double = 2.0 * t3 - 3.0 * t2
        let leftSlopeWeight: Double = t3 - 2.0 * t2 + t
        let rightSlopeWeight: Double = t3 - t2
        let leftValue: Double = (positionWeight + 1.0) * points[segment].y
        let rightValue: Double = -positionWeight * points[upper].y
        let leftSlope: Double = leftSlopeWeight * (slopes[segment] * width)
        let rightSlope: Double = rightSlopeWeight * (slopes[upper] * width)
        return (leftValue + leftSlope) + (rightValue + rightSlope)
    }
}

enum AdvancedColorAdjustments {
    static func apply(to image: CIImage, settings: ImageAdjustments) throws -> CIImage {
        let hslControls = ImageAdjustments.hslControls
        let usesCurves = settings.hasCurves
        let usesLevels = !settings.isNeutral(ImageAdjustments.levelControls)
        let usesHSL = !settings.isNeutral(hslControls.flatMap { $0 })
        guard usesCurves || usesLevels || usesHSL else { return image }

        let curves = ImageAdjustments.CurveChannel.allCases.map { channel in
            AdjustmentCurve(points: settings.curve(channel))
        }
        let black = settings[.blackPoint] / 100
        let white = settings[.whitePoint] / 100
        let exponent = 1 / settings[.gamma]
        let dimension = usesHSL ? 33 : 257
        let inputScale = Double(dimension - 1)
        let levelRange: Double = white - black
        var channels: [SIMD3<Double>] = []
        for index in 0..<dimension {
            let input: Double = Double(index) / inputScale
            let master: Double = usesCurves ? curves[0].value(at: input) : input
            var rgb = SIMD3<Double>(repeating: master)
            for channel in 0..<3 {
                let value: Double = usesCurves ? curves[channel + 1].value(at: master) : master
                rgb[channel] = value
                if usesLevels {
                    let normalized: Double = unit((value - black) / levelRange)
                    rgb[channel] = pow(normalized, exponent)
                }
            }
            channels.append(rgb)
        }

        if !usesHSL {
            var samples: [Float] = []
            samples.reserveCapacity(dimension * 3)
            for rgb in channels {
                samples.append(Float(unit(rgb.x)))
                samples.append(Float(unit(rgb.y)))
                samples.append(Float(unit(rgb.z)))
            }
            let filter = CIFilter.colorCurves()
            filter.inputImage = image
            filter.curvesDomain = CIVector(x: 0, y: 1)
            filter.colorSpace = SceneRenderer.colorSpace
            filter.curvesData = samples.withUnsafeBufferPointer { Data(buffer: $0) }
            guard let output = filter.outputImage else { throw RasterError.adjustmentFailed }
            return output
        }

        var bands: [SIMD3<Double>] = []
        for controls in hslControls {
            let hue: Double = settings[controls[0]] / 360.0
            let saturation: Double = settings[controls[1]] / 100.0
            let lightness: Double = settings[controls[2]] / 100.0
            bands.append(SIMD3<Double>(hue, saturation, lightness))
        }

        var cube: [Float] = []
        cube.reserveCapacity(dimension * dimension * dimension * 4)
        for blue in channels {
            for green in channels {
                for red in channels {
                    let input = SIMD3<Double>(red.x, green.y, blue.z)
                    let rgb = applyHSL(input, bands: bands)
                    cube.append(Float(unit(rgb.x)))
                    cube.append(Float(unit(rgb.y)))
                    cube.append(Float(unit(rgb.z)))
                    cube.append(1)
                }
            }
        }
        let data = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": dimension,
            "inputCubeData": data,
            "inputColorSpace": SceneRenderer.colorSpace
        ])
    }

    private static func applyHSL(_ rgb: SIMD3<Double>, bands: [SIMD3<Double>]) -> SIMD3<Double> {
        let high = max(rgb.x, rgb.y, rgb.z)
        let low = min(rgb.x, rgb.y, rgb.z)
        let chroma = high - low
        guard chroma > 0.000001 else { return rgb }

        let lightness = (high + low) / 2
        let saturation = chroma / (1 - abs(2 * lightness - 1))
        let sector: Double
        if high == rgb.x { sector = (rgb.y - rgb.z) / chroma }
        else if high == rgb.y { sector = (rgb.z - rgb.x) / chroma + 2 }
        else { sector = (rgb.x - rgb.y) / chroma + 4 }

        let hue = wrap(sector / 6)
        let position = hue * Double(bands.count)
        let lower = Int(position) % bands.count
        let upper = (lower + 1) % bands.count
        let fraction = position - floor(position)
        let angle: Double = Double.pi * fraction
        let blend: Double = (1.0 - cos(angle)) / 2.0
        let lowerWeight: Double = 1.0 - blend
        let chromaWeight: Double = min(1.0, saturation * 8.0)
        let lowerBand: SIMD3<Double> = bands[lower] * lowerWeight
        let upperBand: SIMD3<Double> = bands[upper] * blend
        let blendedBand: SIMD3<Double> = lowerBand + upperBand
        let adjustment: SIMD3<Double> = blendedBand * chromaWeight
        let h: Double = wrap(hue + adjustment.x)
        let saturationScale: Double = adjustment.y < 0 ? saturation : 1.0 - saturation
        let lightnessScale: Double = adjustment.z < 0 ? lightness : 1.0 - lightness
        let s: Double = unit(saturation + adjustment.y * saturationScale)
        let l: Double = unit(lightness + adjustment.z * lightnessScale)

        func component(_ n: Double) -> Double {
            let offset: Double = n + h * 12.0
            let k: Double = offset.truncatingRemainder(dividingBy: 12.0)
            let amplitude: Double = s * min(l, 1.0 - l)
            let ramp: Double = max(-1.0, min(k - 3.0, 9.0 - k, 1.0))
            return l - amplitude * ramp
        }
        let red: Double = component(0)
        let green: Double = component(8)
        let blue: Double = component(4)
        return SIMD3<Double>(red, green, blue)
    }

    private static func wrap(_ value: Double) -> Double { value - floor(value) }
    private static func unit(_ value: Double) -> Double { min(1, max(0, value)) }
}
