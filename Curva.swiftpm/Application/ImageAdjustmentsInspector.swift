import SwiftUI

struct ImageAdjustmentsInspector: View {
    let object: CanvasObject
    let interaction: (ImageAdjustments.Control, Bool) -> Void
    let curveInteraction: (Bool) -> Void
    let preview: (CanvasObject) -> Void

    private enum Section: String, CaseIterable {
        case general = "General"
        case curves = "Curves"
        case hsl = "HSL"
    }

    private static let curveChannels: [(name: String, color: Color)] = [
        ("RGB", .white), ("Red", .red), ("Green", .green), ("Blue", .blue)
    ]
    private static let hslRanges: [(name: String, color: Color)] = [
        ("Red", .red), ("Yellow", .yellow), ("Green", .green),
        ("Cyan", .cyan), ("Blue", .blue), ("Magenta", .pink)
    ]

    @State private var section = Section.general
    @State private var expanded = false
    @State private var channel = 0
    @State private var colorRange = 0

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

                sectionButtons
                sectionContent
                .disabled(settings.bypassed)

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

    private var sectionButtons: some View {
        InspectorButtonRow {
            ForEach(Section.allCases, id: \.self) { tab in
                Button {
                    section = tab
                } label: {
                    Text(tab.rawValue)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .buttonStyle(InspectorButtonStyle(selected: section == tab))
                .accessibilityAddTraits(section == tab ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch section {
        case .general:
            ForEach(ImageAdjustments.basicControls + ImageAdjustments.levelControls, id: \.self) {
                slider($0)
            }
        case .curves:
            curves
        case .hsl:
            hsl
        }
    }

    private var curves: some View {
        let selected = ImageAdjustments.CurveChannel.allCases[channel]
        let appearance = Self.curveChannels[channel]
        return VStack(spacing: 8) {
            colorButtons(0..<4, choices: Self.curveChannels, selection: $channel)
            AdjustmentCurveEditor(
                channel: selected, name: appearance.name, color: appearance.color,
                points: Binding(
                    get: { settings.curve(selected) },
                    set: { points in
                        var updated = settings
                        updated.setCurve(points, channel: selected)
                        update(updated)
                    }
                ),
                onEditing: curveInteraction
            )
            Button("Reset Curves") {
                var updated = settings
                updated.resetCurves()
                update(updated)
            }
            .buttonStyle(InspectorButtonStyle())
            .disabled(!settings.hasCurves)
        }
    }

    private var hsl: some View {
        VStack(spacing: 8) {
            colorButtons(0..<3, choices: Self.hslRanges, selection: $colorRange)
            colorButtons(3..<6, choices: Self.hslRanges, selection: $colorRange)
            let controls = ImageAdjustments.hslControls[colorRange]
            VStack(spacing: 8) {
                slider(controls[0], title: "Hue")
                slider(controls[1], title: "Saturation")
                slider(controls[2], title: "Lightness")
            }
            .id(colorRange)
            resetButton("Reset HSL", controls: ImageAdjustments.hslControls.flatMap { $0 })
        }
    }

    private func colorButtons(
        _ indices: Range<Int>, choices: [(name: String, color: Color)], selection: Binding<Int>
    ) -> some View {
        InspectorButtonRow {
            ForEach(indices, id: \.self) { index in
                let choice = choices[index]
                let selected = selection.wrappedValue == index
                Button {
                    selection.wrappedValue = index
                } label: {
                    Circle()
                        .fill(choice.color)
                        .frame(width: 14, height: 14)
                        .padding(3)
                        .overlay {
                            Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 1)
                        }
                }
                .buttonStyle(InspectorButtonStyle(selected: selected))
                .accessibilityLabel(choice.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func slider(_ control: ImageAdjustments.Control, title: String? = nil) -> some View {
        InspectorSliderField(
            title: title ?? control.rawValue,
            value: Binding(
                get: { settings[control] },
                set: { value in
                    var updated = settings
                    updated[control] = value
                    update(updated)
                }
            ),
            range: control.range,
            defaultValue: control.defaultValue,
            step: 0.1,
            accessibilityTitle: control.rawValue,
            precisionDrag: true,
            onEditing: { interaction(control, $0) }
        )
    }

    private func resetButton(_ title: String, controls: [ImageAdjustments.Control]) -> some View {
        Button(title) {
            var updated = settings
            updated.reset(controls)
            update(updated)
        }
        .buttonStyle(InspectorButtonStyle())
        .disabled(settings.isNeutral(controls))
    }

    private func update(_ settings: ImageAdjustments) {
        var edited = object
        edited.raster?.adjustments = settings.isNeutral && !settings.bypassed ? nil : settings
        if edited != object { preview(edited) }
    }
}
