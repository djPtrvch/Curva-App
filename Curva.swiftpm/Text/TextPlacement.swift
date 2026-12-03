import CoreGraphics

enum TextPlacement {
    case alongPath
    case insideShape

    init?(source: CanvasObject) {
        switch source.kind {
        case .line:
            self = .alongPath
        case .path:
            guard let path = source.vectorPath else { return nil }
            self = path.closed ? .insideShape : .alongPath
        case .rectangle, .roundedRectangle, .ellipse, .polygon:
            self = .insideShape
        case .text, .image, .group:
            return nil
        }
    }

    var title: String {
        switch self {
        case .alongPath: "Text on Path"
        case .insideShape: "Text in Shape"
        }
    }

    func makeLayer(from source: CanvasObject) -> CanvasObject? {
        let path = source.documentPath
        var frame = path.boundingBoxOfPath
        guard !frame.isNull else { return nil }

        var settings: TextSettings
        switch self {
        case .alongPath:
            let length = TextCurve(path: path).length
            guard length > 0 else { return nil }
            let size = min(140, max(6, Double(length) / 4))
            let margin = CGFloat(size) * 2
            frame = frame.insetBy(dx: -margin, dy: -margin)
            guard let baseline = VectorPath(converting: path, in: frame), !baseline.closed else { return nil }
            settings = TextSettings(size: size, baseline: baseline)
        case .insideShape:
            guard frame.width >= 1, frame.height >= 1,
                  let container = VectorPath(converting: path, in: frame), container.closed else { return nil }
            let size = min(140, max(6, Double(min(frame.width, frame.height)) * 0.12))
            settings = TextSettings(size: size, container: container)
        }

        var layer = CanvasObject(kind: .text, x: Double(frame.minX), y: Double(frame.minY),
                                 width: Double(frame.width), height: Double(frame.height))
        layer.color = .graphite
        layer.parentID = source.parentID
        layer.text = settings
        return layer.isValid ? layer : nil
    }
}
