import Foundation
import CoreGraphics

enum SceneRenderer {
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func draw(
        _ artboard: Artboard,
        in context: CGContext,
        background: ObjectColor?,
        previews: [UUID: CanvasObject] = [:],
        rasterPreview: ((UUID, RasterReference, CGImage) -> CGImage)? = nil,
        image: (RasterReference) throws -> CGImage?
    ) throws {
        context.saveGState()
        defer { context.restoreGState() }
        let page = CGRect(x: 0, y: 0, width: CGFloat(artboard.width), height: CGFloat(artboard.height))
        if let background {
            context.setFillColor(background.cgColor)
            context.fill(page)
        }
        context.clip(to: page)
        context.interpolationQuality = .high
        let hierarchy = LayerHierarchy(artboard.objects)
        for root in hierarchy.directChildren(of: nil) {
            try drawLayer(root, hierarchy: hierarchy, previews: previews, in: context, rasterPreview: rasterPreview, image: image)
        }
    }

    static func drawThumbnail(
        _ original: CanvasObject, hierarchy: LayerHierarchy, in context: CGContext,
        frame: CGRect, image: (RasterReference) -> CGImage?
    ) -> Bool {
        var object = original
        object.hidden = false
        if let reference = object.raster, image(reference) == nil { return false }

        let bounds = layerBounds(object, hierarchy: hierarchy, previews: [:], includingEffects: true)
        guard !bounds.isNull, !bounds.isEmpty, bounds.width.isFinite, bounds.height.isFinite else { return false }
        let interior = frame.insetBy(dx: 2, dy: 2)
        let scale = min(interior.width / bounds.width, interior.height / bounds.height)
        guard scale.isFinite, scale > 0 else { return false }

        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: frame)
        context.interpolationQuality = .high
        context.translateBy(x: interior.midX, y: interior.midY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        do {
            try drawLayer(object, hierarchy: hierarchy, previews: [:], in: context, image: image)
            return true
        } catch {
            return false
        }
    }

    static func sample(_ artboard: Artboard, at point: CGPoint, images: [UUID: CGImage]) -> RGBA? {
        guard (0..<CGFloat(artboard.width)).contains(point.x), (0..<CGFloat(artboard.height)).contains(point.y),
              let context = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
              ), let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.translateBy(x: 0.5 - point.x, y: 0.5 + point.y)
        context.scaleBy(x: 1, y: -1)
        do {
            try draw(artboard, in: context, background: artboard.background) { images[$0.id] }
            let alpha = Double(bytes[3])
            if alpha == 0 { return RGBA(red: 0, green: 0, blue: 0, alpha: 0) }
            return RGBA(red: min(1, Double(bytes[0]) / alpha), green: min(1, Double(bytes[1]) / alpha),
                        blue: min(1, Double(bytes[2]) / alpha), alpha: alpha / 255)
        } catch {
            return nil
        }
    }

    private static func drawLayer(
        _ original: CanvasObject, hierarchy: LayerHierarchy, previews: [UUID: CanvasObject],
        in context: CGContext, rasterPreview: ((UUID, RasterReference, CGImage) -> CGImage)? = nil,
        image: (RasterReference) throws -> CGImage?
    ) throws {
        let object = previews[original.id] ?? original
        let style = object.style ?? .fallback(for: object)
        guard !object.hidden, style.opacity > 0 else { return }
        let children = object.kind == .group ? hierarchy.directChildren(of: object.id) : []
        let compositing = style.opacity < 1 || style.blend != .normal
        let hasEffects = style.effects?.isActive == true
        let bounds = (compositing || hasEffects || style.mask != nil) ?
            layerBounds(object, hierarchy: hierarchy, previews: previews, includingEffects: false) : .null

        func drawContent(_ target: CGContext) throws {
            target.saveGState()
            defer { target.restoreGState() }
            if let mask = style.mask {
                let frame = object.kind == .group ? bounds : object.localFrame
                guard !frame.isNull else { return }
                let shape = mask == .ellipse ? CGPath(ellipseIn: frame, transform: nil) : CGPath(rect: frame, transform: nil)
                var transform = object.documentTransform
                target.addPath(object.kind == .group ? shape : (shape.copy(using: &transform) ?? shape))
                target.clip()
            }
            if object.kind == .group {
                for child in children {
                    try drawLayer(child, hierarchy: hierarchy, previews: previews, in: target, rasterPreview: rasterPreview, image: image)
                }
            } else if let reference = object.raster {
                if let bitmap = try image(reference) {
                    let adjusted: CGImage
                    if let rasterPreview {
                        adjusted = rasterPreview(object.id, reference, bitmap)
                    } else {
                        adjusted = try RasterAdjustmentRenderer.render(bitmap, reference: reference)
                    }
                    try drawImage(adjusted, object: object, reference: reference, in: target)
                }
            } else if let text = object.text {
                drawText(text, object: object, style: style, in: target)
            } else {
                drawShape(object, style: style, in: target)
            }
        }

        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(CGFloat(style.opacity))
        context.setBlendMode(style.blend.cgMode)
        if let effects = style.effects, hasEffects, !bounds.isNull,
           let result = try LayerEffectRenderer.render(effects, bounds: bounds, destination: context, draw: drawContent) {
            drawTopDown(result.image, in: result.rect, target: context)
            return
        }

        let needsIsolation = compositing && (object.kind == .group || object.kind == .text
            || (!object.isOpenPath && style.fill != .none && style.stroke.width > 0)
            || (object.isOpenPath && style.stroke.hasMarkers))
        if needsIsolation {
            guard !bounds.isNull else { return }
            context.clip(to: bounds.insetBy(dx: -2, dy: -2))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { context.endTransparencyLayer() }
            try drawContent(context)
        } else {
            try drawContent(context)
        }
    }

    private static func layerBounds(
        _ original: CanvasObject, hierarchy: LayerHierarchy, previews: [UUID: CanvasObject], includingEffects: Bool
    ) -> CGRect {
        let object = previews[original.id] ?? original
        let style = object.style ?? .fallback(for: object)
        guard !object.hidden, style.opacity > 0 else { return .null }
        let bounds: CGRect
        if object.kind == .group {
            bounds = hierarchy.directChildren(of: object.id).reduce(CGRect.null) {
                $0.union(layerBounds($1, hierarchy: hierarchy, previews: previews, includingEffects: true))
            }
        } else {
            let margin = CGFloat(style.stroke.width) * ShapeStroke.miterLimit + 1
            let pathBounds = object.documentPath.boundingBoxOfPath.insetBy(dx: -margin, dy: -margin)
            bounds = object.strokeMarkers(for: style.stroke).reduce(pathBounds) {
                $0.union($1.ink.boundingBoxOfPath.insetBy(dx: -1, dy: -1))
            }
        }
        if includingEffects, let effects = style.effects, effects.isActive {
            return LayerEffectRenderer.expanded(bounds, effects: effects)
        }
        return bounds
    }

    private static func drawText(
        _ settings: TextSettings, object: CanvasObject, style: LayerStyle, in context: CGContext
    ) {
        let gradient = style.fill.gradientFill
        let hasStroke = style.stroke.width > 0
        if !gradient && !hasStroke {
            if style.fill == .solid { TextRenderer.draw(settings, object: object, in: context) }
            return
        }

        let ink = TextRenderer.glyphInk(settings, object: object)
        var transform = object.documentTransform
        let frame = object.localFrame
        if style.fill != .none {
            context.saveGState()
            if gradient {
                context.addPath(CGPath(rect: frame, transform: &transform))
                context.clip()
                if let path = settings.container?.path(in: frame).copy(using: &transform) {
                    context.addPath(path)
                    context.clip(using: .evenOdd)
                }
                if !ink.path.isEmpty {
                    drawGradient(style.gradient, mode: style.fill, object: object, path: ink.path, in: context)
                }
                ink.drawNativeGlyphs(in: context)
            } else {
                TextRenderer.draw(settings, object: object, in: context)
            }
            context.restoreGState()
        }
        guard hasStroke, !ink.path.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if let path = settings.container?.path(in: frame).copy(using: &transform) {
            context.addPath(path)
            context.clip(using: .evenOdd)
        } else {
            let margin = CGFloat(style.stroke.width) * ShapeStroke.miterLimit
            let padded = frame.insetBy(dx: -margin, dy: -margin)
            context.addPath(CGPath(rect: padded, transform: &transform))
            context.clip()
        }
        drawStroke(style.stroke, path: ink.path, closed: true, in: context)
    }

    private static func drawShape(_ object: CanvasObject, style: LayerStyle, in context: CGContext) {
        let path = object.documentPath
        if !object.isOpenPath {
            switch style.fill {
            case .solid:
                context.addPath(path)
                context.setFillColor(style.customFill?.cgColor ?? object.color.cgColor)
                context.fillPath()
            case .linear, .radial, .angular:
                drawGradient(style.gradient, mode: style.fill, object: object, path: path, in: context)
            case .none:
                break
            }
        }
        guard style.stroke.width > 0 else { return }
        let markers = object.strokeMarkers(for: style.stroke)
        if markers.isEmpty {
            let centerline = object.strokeCenterline(for: path, placement: style.stroke.placement)
            drawStroke(style.stroke, path: path, closed: !object.isOpenPath, in: context, centerline: centerline)
        } else {
            drawMarkedStroke(style.stroke, path: path, markers: markers, in: context)
        }
    }

    private static func drawGradient(
        _ value: ShapeGradient, mode: FillMode, object: CanvasObject, path: CGPath, in context: CGContext
    ) {
        let stops = value.renderedStops
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(path)
        context.clip()
        context.concatenate(object.documentTransform)
        let geometry = GradientGeometry(frame: object.localFrame, value: value)
        let center = geometry.center
        let radius = geometry.radius
        let scale = CGFloat(value.radiusScale ?? 1)

        if mode == .angular {
            guard let texture = AngularGradientBitmap.image(stops: stops) else { return }
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: CGFloat(value.angle) * .pi / 180)
            drawTopDown(texture, in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), target: context)
            return
        }

        let colors = stops.map { $0.color.cgColor } as CFArray
        let positions = stops.map { CGFloat($0.position) }
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: positions) else { return }
        if mode == .radial {
            context.translateBy(x: center.x, y: center.y)
            context.scaleBy(x: CGFloat(value.radialAspect ?? 1), y: 1)
            context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                       endCenter: .zero, endRadius: radius * scale, options: .drawsAfterEndLocation)
        } else {
            let x = cos(geometry.angle)
            let y = sin(geometry.angle)
            let distance = geometry.distance * scale
            context.drawLinearGradient(
                gradient, start: CGPoint(x: center.x - x * distance, y: center.y - y * distance),
                end: CGPoint(x: center.x + x * distance, y: center.y + y * distance),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
    }

    private static func drawMarkedStroke(
        _ stroke: ShapeStroke, path: CGPath, markers: [StrokeMarkerGeometry], in context: CGContext
    ) {
        let color = stroke.customColor?.cgColor ?? stroke.color.cgColor
        context.saveGState()
        defer { context.restoreGState() }
        let translucent = color.alpha < 1
        let ink = color.copy(alpha: 1) ?? color
        if translucent {
            context.setAlpha(color.alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        context.saveGState()
        let margin = CGFloat(stroke.width) * ShapeStroke.miterLimit + 1
        let strokeBounds = path.boundingBoxOfPath.insetBy(dx: -margin, dy: -margin)
        for marker in markers {
            guard let clearance = marker.clearance else { continue }
            context.addRect(strokeBounds)
            context.addPath(clearance)
            context.clip(using: .evenOdd)
        }
        drawStroke(stroke, path: path, closed: false, in: context, ink: ink)
        context.restoreGState()

        context.setFillColor(ink)
        for marker in markers {
            context.addPath(marker.ink)
            context.fillPath()
        }
        if translucent { context.endTransparencyLayer() }
    }

    static func drawStroke(
        _ stroke: ShapeStroke, path: CGPath, closed: Bool, in context: CGContext,
        ink: CGColor? = nil, centerline: CGPath? = nil
    ) {
        guard stroke.width > 0 else { return }
        let color = ink ?? stroke.customColor?.cgColor ?? stroke.color.cgColor

        if !closed, let outline = ProfiledStroke.outline(for: path, stroke: stroke) {
            context.saveGState()
            defer { context.restoreGState() }
            if stroke.dash > 0 {
                let dashed = path.copy(dashingWithPhase: 0, lengths: stroke.safeDashLengths)
                let clip = dashed.copy(strokingWithWidth: CGFloat(stroke.width), lineCap: .square,
                                       lineJoin: stroke.cgJoin, miterLimit: ShapeStroke.miterLimit)
                context.addPath(clip)
                context.clip()
            }
            context.addPath(outline)
            context.setFillColor(color)
            context.fillPath()
            return
        }

        context.saveGState()
        defer { context.restoreGState() }
        let placement = closed ? (stroke.placement ?? .center) : .center
        let width = CGFloat(stroke.width)
        if placement == .inside {
            context.addPath(path)
            context.clip(using: .winding)
        } else if placement == .outside {
            let margin = width * ShapeStroke.miterLimit + 1
            let bounds = path.boundingBoxOfPath.insetBy(dx: -margin, dy: -margin)
            guard !bounds.isNull, !bounds.isEmpty else { return }
            context.addRect(bounds)
            context.addPath(path.normalized(using: .winding))
            context.clip(using: .evenOdd)
        }

        context.addPath(centerline ?? path)
        context.setStrokeColor(color)
        context.setLineWidth(placement == .center ? width : width * 2)
        context.setLineCap(stroke.cgCap)
        context.setLineJoin(stroke.cgJoin)
        context.setMiterLimit(ShapeStroke.miterLimit)
        if stroke.dash > 0 {
            context.setLineDash(phase: 0, lengths: stroke.safeDashLengths)
        }
        context.strokePath()
    }

    static func drawTopDown(_ image: CGImage, in frame: CGRect, target: CGContext) {
        target.saveGState()
        target.translateBy(x: frame.minX, y: frame.maxY)
        target.scaleBy(x: 1, y: -1)
        target.draw(image, in: CGRect(origin: .zero, size: frame.size))
        target.restoreGState()
    }

    private static func drawImage(_ image: CGImage, object: CanvasObject, reference: RasterReference,
                                  in context: CGContext) throws {
        let frame = object.localFrame
        let source = reference.sourceFrame(in: frame)
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(object.documentTransform)
        context.clip(to: frame)
        let masks = reference.visibleMasks
        for mask in masks {
            guard let lasso = mask.lasso else { continue }
            let coverage = CGMutablePath()
            if mask.inverted { coverage.addRect(source) }
            coverage.addPath(lasso.path(in: source))
            context.addPath(coverage)
            context.clip(using: .evenOdd)
        }

        context.translateBy(x: source.minX, y: source.maxY)
        context.scaleBy(x: 1, y: -1)
        let sourceFrame = CGRect(origin: .zero, size: source.size)
        for mask in masks where mask.lasso == nil {
            let bitmap: CGImage
            if let foreground = mask.foregroundPNG {
                let base = try ForegroundMask.bitmap(foreground, inset: mask.edgeInset ?? 0)
                bitmap = try RasterMaskBrush.render(base: base, strokes: mask.brushStrokes ?? [],
                                                     reference: reference, width: image.width, height: image.height)
            } else if let wand = mask.wand {
                bitmap = try RasterWandRenderer.image(for: wand, inverted: mask.inverted)
            } else {
                bitmap = try RasterLayerMaskRenderer.image(for: mask)
            }
            context.clip(to: sourceFrame, mask: bitmap)
        }
        context.draw(image, in: sourceFrame)
    }
}

extension ObjectColor {
    var rgba: RGBA {
        let rgb: (Double, Double, Double)
        switch self {
        case .graphite: rgb = (0.16, 0.16, 0.16)
        case .blue: rgb = (0, 0.48, 1)
        case .purple: rgb = (0.69, 0.32, 0.87)
        case .orange: rgb = (1, 0.58, 0)
        case .green: rgb = (0.20, 0.78, 0.35)
        case .white: rgb = (1, 1, 1)
        }
        return RGBA(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
    }

    var cgColor: CGColor { rgba.cgColor }
}

extension RGBA {
    var cgColor: CGColor {
        CGColor(colorSpace: SceneRenderer.colorSpace, components: [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)])
            ?? CGColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}

private extension LayerBlend {
    var cgMode: CGBlendMode {
        switch self {
        case .normal: .normal
        case .multiply: .multiply
        case .screen: .screen
        case .overlay: .overlay
        case .darken: .darken
        case .lighten: .lighten
        case .colorDodge: .colorDodge
        case .colorBurn: .colorBurn
        case .softLight: .softLight
        case .hardLight: .hardLight
        case .difference: .difference
        case .exclusion: .exclusion
        case .hue: .hue
        case .saturation: .saturation
        case .color: .color
        case .luminosity: .luminosity
        }
    }
}
