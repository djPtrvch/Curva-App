import SwiftUI

struct RasterCropFields: View {
    let object: CanvasObject
    let interaction: (Bool) -> Void
    let preview: (CanvasObject) -> Void
    @State private var expanded = true
    @State private var fields: [String]
    @State private var scrubbing = false
    @FocusState private var fieldFocus: Int?

    init(
        object: CanvasObject, interaction: @escaping (Bool) -> Void,
        preview: @escaping (CanvasObject) -> Void
    ) {
        self.object = object
        self.interaction = interaction
        self.preview = preview
        _fields = State(initialValue: Self.format(object))
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 6) {
                field("Left %", index: 0)
                field("Top %", index: 1)
                field("Right %", index: 2)
                field("Bottom %", index: 3)
                Button("Reset Crop") {
                    fieldFocus = nil
                    fields = Array(repeating: "0", count: 4)
                }
                .buttonStyle(InspectorButtonStyle())
                .disabled(object.raster?.crop == RasterCrop())
            }
            .padding(.top, 8)
        } label: {
            InspectorHeading(title: "Crop", symbol: "crop", main: true)
        }
        .onChange(of: fields) { _, _ in
            if let value, let edited = object.cropped(to: value), edited != object { preview(edited) }
        }
        .onChange(of: object.raster?.crop) { _, crop in
            if value != crop { fields = Self.format(object) }
        }
        .onChange(of: fieldFocus != nil || scrubbing) { _, active in interaction(active) }
        .onDisappear { interaction(false) }
    }

    private func field(_ label: String, index: Int) -> some View {
        InspectorFieldRow(title: label) {
            let opposite = InspectorNumber.parse(fields[(index + 2) % 4]) ?? 0
            let upper = max(0, ((99 - opposite) * 10).rounded(.down) / 10)
            InspectorNumericField(title: label, text: $fields[index], focus: $fieldFocus,
                                  key: index, range: 0...upper, defaultValue: 0, sensitivity: 0.25) { scrubbing = $0 }
        }
    }

    private var value: RasterCrop? {
        let values = fields.compactMap(InspectorNumber.parse)
        guard values.count == 4 else { return nil }
        let current = object.raster?.crop ?? RasterCrop()
        let stored = [current.left, current.top, current.right, current.bottom]
        let amounts = zip(values, stored).map { entered, previous in
            entered == previous * 100 ? previous : entered / 100
        }
        let crop = RasterCrop(left: amounts[0], top: amounts[1], right: amounts[2], bottom: amounts[3])
        return crop.isValid ? crop : nil
    }

    private static func format(_ object: CanvasObject) -> [String] {
        let crop = object.raster?.crop ?? RasterCrop()
        return [crop.left, crop.top, crop.right, crop.bottom].map { String($0 * 100) }
    }
}
