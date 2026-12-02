import CoreGraphics
import Foundation
import SwiftUI

struct StrokeEndControl: View {
    let title: String
    let atStart: Bool
    @Binding var selection: StrokeMarker
    @State private var choosing = false

    var body: some View {
        InspectorFieldRow(title: title) {
            Button {
                choosing.toggle()
            } label: {
                StrokeEndThumbnail(marker: selection, atStart: atStart)
                    .frame(width: 72, height: 32)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(Text(selection.rawValue))
            .popover(isPresented: $choosing) {
                palette.presentationCompactAdaptation(.popover)
            }
        }
    }

    private var palette: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(100), spacing: 8), count: 2), spacing: 8) {
            ForEach(StrokeMarker.allCases.filter { $0 != .none }) { marker in
                Button {
                    selection = marker
                    choosing = false
                } label: {
                    StrokeEndThumbnail(marker: marker, atStart: atStart)
                        .frame(width: 84, height: 46)
                }
                .buttonStyle(InspectorButtonStyle(selected: selection == marker))
                .accessibilityLabel(marker.rawValue)
                .accessibilityAddTraits(selection == marker ? .isSelected : [])
                .help(marker.rawValue)
            }
        }
        .padding(12)
    }
}

private struct StrokeEndThumbnail: View {
    let marker: StrokeMarker
    let atStart: Bool

    var body: some View {
        Canvas { context, size in
            let sampleWidth: CGFloat = 5
            let center = size.height / 2
            let left: CGFloat = atStart ? 15 : 8
            let right = size.width - (atStart ? 8 : 15)
            let nodes = [
                PathNode(anchor: CGPoint(x: left, y: center)),
                PathNode(anchor: CGPoint(x: right, y: center))
            ]
            guard var object = VectorPath.object(nodes: nodes, closed: false) else { return }
            var style = LayerStyle.fallback(for: object)
            style.stroke = ShapeStroke(color: .white, width: Double(sampleWidth),
                                      startMarker: atStart ? marker : .butt,
                                      endMarker: atStart ? .butt : marker)
            object.style = style
            let artboard = Artboard(id: object.id, width: Int(size.width.rounded(.up)),
                                    height: Int(size.height.rounded(.up)), objects: [object])
            context.withCGContext { target in
                if marker.cap != nil {
                    let end = atStart ? left : right
                    target.saveGState()
                    target.setStrokeColor(ObjectColor.white.cgColor)
                    target.setAlpha(0.35)
                    target.setLineWidth(1)
                    target.move(to: CGPoint(x: end, y: center - 9))
                    target.addLine(to: CGPoint(x: end, y: center + 9))
                    target.strokePath()
                    target.restoreGState()
                }
                _ = try? SceneRenderer.draw(artboard, in: target, background: nil) { _ in nil }
            }
        }
        .accessibilityHidden(true)
    }
}
