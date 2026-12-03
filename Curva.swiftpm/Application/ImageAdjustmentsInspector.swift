import SwiftUI

struct ImageAdjustmentsInspector: View {
    let object: CanvasObject
    let interaction: (ImageAdjustments.Control, Bool) -> Void
    let preview: (CanvasObject) -> Void

    @State private var expanded = false

    private var settings: ImageAdjustments { object.raster?.adjustments ?? ImageAdjustments() }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 10) {
                Toggle("Enable Adjustments", isOn: Binding(
                    get: { !settings.bypassed },
                    set: { enabled in
                        var updated = settings
                        updated.bypassed = !enabled
                        update(updated)
                    }
                ))
                .font(.footnote)

                ForEach(ImageAdjustments.Control.allCases, id: \.self) { control in
                    InspectorSliderField(
                        title: control.rawValue,
                        value: Binding(
                            get: { settings[control] },
                            set: { value in
                                var updated = settings
                                updated[control] = value
                                update(updated)
                            }
                        ),
                        range: control.range,
                        defaultValue: 0,
                        step: 0.1,
                        precisionDrag: true,
                        onEditing: { interaction(control, $0) }
                    )
                    .disabled(settings.bypassed)
                }

                Button("Reset All") {
                    var updated = settings
                    updated.reset()
                    update(updated)
                }
                .buttonStyle(InspectorButtonStyle())
                .disabled(settings.isNeutral)
            }
            .padding(.top, 8)
        } label: {
            InspectorHeading(title: "Image Adjustments", symbol: "slider.horizontal.3", main: true)
        }
    }

    private func update(_ settings: ImageAdjustments) {
        var edited = object
        edited.raster?.adjustments = settings.isNeutral && !settings.bypassed ? nil : settings
        if edited != object { preview(edited) }
    }
}
