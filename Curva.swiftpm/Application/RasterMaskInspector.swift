import SwiftUI

struct RasterMaskInspector: View {
    let mask: RasterLayerMask?
    let preview: (RasterLayerMask?) -> Void

    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 8) {
                InspectorButtonRow {
                    shapeButton(.linear)
                    shapeButton(.radial)
                }
                if let mask {
                    InspectorToggleRow(title: "Enable Mask", isOn: Binding(
                        get: { !mask.bypassed },
                        set: { set(\.bypassed, value: !$0) }
                    ))
                    Button("Remove Mask") { preview(nil) }
                        .buttonStyle(InspectorButtonStyle())
                }
            }
        } label: {
            InspectorHeading(title: "Raster Mask", symbol: "square.on.square", main: true)
        }
    }

    private func shapeButton(_ shape: RasterLayerMask.Shape) -> some View {
        let selected = mask?.editable.shape == shape
        return Button {
            guard !selected else { return }
            var updated = mask?.editable ?? RasterLayerMask(shape: shape)
            if updated.shape != shape {
                updated.shape = shape
                updated.inverted = false
                updated.lasso = nil
                updated.wand = nil
                updated.foregroundPNG = nil
                updated.edgeInset = nil
                updated.brushStrokes = nil
            }
            preview(updated)
        } label: {
            Text(shape.rawValue)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .buttonStyle(InspectorButtonStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func set<Value>(_ property: WritableKeyPath<RasterLayerMask, Value>, value: Value) {
        guard var updated = mask else { return }
        updated[keyPath: property] = value
        preview(updated)
    }
}
