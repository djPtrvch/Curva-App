import CoreGraphics
import Foundation

enum ArrowClearanceChecks {
    static func run() -> ProbeResult {
        let name = "Arrow shaft clearance"
        let start = PathNode(anchor: CGPoint(x: 30, y: 40))
        let end = PathNode(anchor: CGPoint(x: 130, y: 40))
        guard var line = VectorPath.object(nodes: [start, end], closed: false),
              var document = try? ProjectDocument(name: "Arrow shaft clearance") else {
            return ProbeResult(name, false, "Could not create an open path.")
        }
        document.artboards[0].background = .white
        let boardColor = ObjectColor.white.rgba
        let shaft = CGPoint(x: 100.5, y: 40.5)
        for tip in [StrokeMarker.sharpArrow, .draftingArrow] {
            let stroke = ShapeStroke(color: .blue, width: 12, endMarker: tip, endMarkerScale: 0.5)
            line.style = LayerStyle(fill: .none, stroke: stroke)
            document.artboards[0].objects = [line]
            let board = document.artboards[0]
            guard let outline = line.outlinedStroke(),
                  let marker = line.strokeMarkers(for: stroke).first,
                  marker.clearance?.contains(end.anchor.cgPoint) == true,
                  let shaftColor = SceneRenderer.sample(board, at: shaft, images: [:]),
                  shaftColor != boardColor, outline.documentPath.contains(shaft) else {
                return ProbeResult(name, false, "Missing tip clearance or shaft ink for \(tip.rawValue).")
            }
            if tip == .sharpArrow {
                let corner = CGPoint(x: 128.5, y: 45.5)
                guard !marker.ink.contains(corner), marker.clearance?.contains(corner) == true,
                      SceneRenderer.sample(board, at: corner, images: [:]) == boardColor,
                      !outline.documentPath.contains(corner) else {
                    return ProbeResult(name, false, "The shaft protruded next to the sharp arrow.")
                }
            }
        }
        return ProbeResult(name, true, "Both arrow styles clear the shaft at the head in rendering and Outline Stroke.")
    }
}
