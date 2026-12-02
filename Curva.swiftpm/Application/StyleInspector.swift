import SwiftUI

struct StyleInspector: View {
    let object: CanvasObject
    let interaction: (InspectorInteraction, Bool) -> Void
    let preview: (CanvasObject) -> Void
    @State private var expanded = true
    @State private var draft: LayerStyle
    @State private var numbers: [String]
    @State private var usesDashes: Bool
    @State private var scrubbing = false
    @State private var showingProfileChoices = false
    @FocusState private var fieldFocus: Int?

    init(
        object: CanvasObject, interaction: @escaping (InspectorInteraction, Bool) -> Void,
        preview: @escaping (CanvasObject) -> Void
    ) {
        self.object = object
        self.interaction = interaction
        self.preview = preview
        let style = object.style ?? .fallback(for: object)
        _draft = State(initialValue: style)
        _numbers = State(initialValue: Self.format(style))
        _usesDashes = State(initialValue: style.stroke.dash > 0)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                section("Compositing", icon: "circle.lefthalf.filled") {
                    InspectorSliderField(title: "Opacity", value: $draft.opacity,
                                         range: 0...1, defaultValue: 1, step: 0.01, percent: true) {
                        interaction(.opacity, $0)
                    }
                    LabeledContent("Blend Mode") {
                        Picker("Blend Mode", selection: $draft.blend) {
                            ForEach(LayerBlend.allCases) { mode in Text(mode.rawValue).tag(mode) }
                        }
                        .labelsHidden()
                    }
                }
                if object.kind == .text {
                    Divider()
                    section("Color", icon: "paintpalette") {
                        colorPicker("Text Color", selection: $draft.customFill, fallback: object.color)
                    }
                } else if object.kind != .image && object.kind != .group {
                    if !object.isOpenPath {
                        Divider()
                        fillOptions
                    }
                    Divider()
                    strokeOptions
                }
                Divider()
                LayerEffectFields(style: $draft, interaction: interaction)
            }
            .padding(.top, 8)
        } label: {
            InspectorHeading(title: "Appearance", symbol: "paintbrush", main: true)
        }
        .onChange(of: draft) { _, _ in publish() }
        .onChange(of: numbers) { _, _ in publish() }
        .onChange(of: usesDashes) { _, _ in publish() }
        .onChange(of: currentStyle) { _, updated in
            guard candidate != updated else { return }
            draft = updated
            numbers = Self.format(updated)
            usesDashes = updated.stroke.dash > 0
        }
        .onChange(of: fieldFocus != nil || scrubbing) { _, active in interaction(.appearanceField, active) }
        .onDisappear {
            interaction(.appearanceField, false)
            interaction(.opacity, false)
            interaction(.gradientCenter, false)
        }
    }

    private var fillOptions: some View {
        section("Fill", icon: "paintpalette") {
            LabeledContent("Fill Type") {
                Picker("Fill Type", selection: $draft.fill) {
                    ForEach(FillMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .labelsHidden()
            }
            if draft.fill == .solid {
                colorPicker("Fill Color", selection: $draft.customFill, fallback: object.color)
            } else if draft.fill.gradientFill {
                GradientStopFields(gradient: $draft.gradient, interaction: interaction)
                if draft.fill != .radial { numberField("Gradient Angle", index: 0) }
                gradientCenter("Center X", value: $draft.gradient.centerX)
                gradientCenter("Center Y", value: $draft.gradient.centerY)
            }
        }
    }

    private var strokeOptions: some View {
        section("Stroke", icon: "pencil.tip") {
            colorPicker("Stroke Color", selection: $draft.stroke.customColor, fallback: draft.stroke.color)
            numberField("Width", index: 1)
            if !object.isOpenPath {
                LabeledContent("Position") {
                    Picker("Stroke Position", selection: Binding(
                        get: { draft.stroke.placement ?? .center }, set: { draft.stroke.placement = $0 }
                    )) {
                        ForEach(StrokePlacement.allCases) { place in Text(place.rawValue).tag(place) }
                    }
                    .labelsHidden()
                }
            }
            if object.isOpenPath {
                profilePicker
                Divider()
                strokeEndPicker("Start", atStart: true)
                Divider()
                strokeEndPicker("End", atStart: false)
                Divider()
            }
            InspectorToggleRow(title: "Dashed", isOn: dashed)
            if usesDashes {
                numberField("Dash Length", index: 2)
                numberField("Gap Length", index: 3)
            }
        }
    }

    private var profilePicker: some View {
        let profile = draft.stroke.profile ?? .uniform
        return InspectorFieldRow(title: "Profile") {
            Button {
                showingProfileChoices.toggle()
            } label: {
                BrushProfileThumbnail(profile: profile)
                    .frame(width: 58, height: 32)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stroke Profile")
            .accessibilityValue(Text(profile.rawValue))
            .popover(isPresented: $showingProfileChoices) {
                BrushProfilePicker(selected: profile) { selected in
                    draft.stroke.profile = selected == .uniform ? nil : selected
                    showingProfileChoices = false
                }
                .presentationCompactAdaptation(.popover)
            }
        }
    }

    private func strokeEndPicker(_ title: String, atStart: Bool) -> some View {
        let marker = Binding(
            get: { draft.stroke.termination(atStart: atStart) },
            set: { choice in
                if atStart { draft.stroke.startMarker = choice }
                else { draft.stroke.endMarker = choice }
            }
        )
        return VStack(spacing: 8) {
            StrokeEndControl(title: title, atStart: atStart, selection: marker)
            if marker.wrappedValue.decorates {
                let scale = Binding(
                    get: { (atStart ? draft.stroke.startMarkerScale : draft.stroke.endMarkerScale) ?? 1 },
                    set: { value in
                        if atStart { draft.stroke.startMarkerScale = value }
                        else { draft.stroke.endMarkerScale = value }
                    }
                )
                InspectorSliderField(title: "Marker Size", value: scale,
                                     range: ShapeStroke.markerScaleRange, defaultValue: 1,
                                     step: 0.01, percent: true, accessibilityTitle: "\(title) Marker Size") {
                    interaction(.appearanceField, $0)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorHeading(title: title, symbol: icon)
            content()
        }
    }

    private var currentStyle: LayerStyle {
        object.style ?? .fallback(for: object)
    }

    private var dashed: Binding<Bool> {
        Binding(
            get: { usesDashes },
            set: { enabled in
                usesDashes = enabled
                if enabled {
                    numbers[2] = "24"
                    numbers[3] = "24"
                }
            }
        )
    }

    private func colorPicker(_ title: String, selection: Binding<RGBA?>, fallback: ObjectColor) -> some View {
        InspectorColorField(title: title, value: Binding(
            get: { selection.wrappedValue ?? fallback.rgba },
            set: { selection.wrappedValue = $0 }
        ), onEditing: { interaction(.appearanceColor, $0) })
    }

    private func gradientCenter(_ title: String, value: Binding<Double?>) -> some View {
        let binding = Binding(get: { value.wrappedValue ?? 0.5 }, set: { value.wrappedValue = $0 })
        return InspectorSliderField(title: title, value: binding, range: 0...1, defaultValue: 0.5, step: 0.01, percent: true) {
            interaction(.gradientCenter, $0)
        }
    }

    private func numberField(_ title: String, index: Int) -> some View {
        InspectorFieldRow(title: title) {
            let limits: ClosedRange<Double> = switch index {
            case 0: -3_600...3_600
            case 1: 0...ShapeStroke.maximumWidth
            default: 0.1...3_000
            }
            let defaults = [ShapeGradient().angle, LayerStyle.fallback(for: object).stroke.width, 24, 24]
            InspectorNumericField(title: title, text: $numbers[index], focus: $fieldFocus,
                                  key: index, range: limits, defaultValue: defaults[index]) { scrubbing = $0 }
        }
    }

    private var candidate: LayerStyle? {
        var edited = draft
        if object.kind != .image && object.kind != .text && object.kind != .group {
            guard let width = InspectorNumber.parse(numbers[1]) else { return nil }
            edited.stroke.width = width
            if edited.fill == .linear || edited.fill == .angular {
                guard let angle = InspectorNumber.parse(numbers[0]) else { return nil }
                edited.gradient.angle = angle
            }
            if usesDashes {
                guard let dash = InspectorNumber.parse(numbers[2]), dash > 0,
                      let gap = InspectorNumber.parse(numbers[3]), gap > 0 else { return nil }
                edited.stroke.dash = dash
                edited.stroke.gap = gap
            } else {
                edited.stroke.dash = 0
                edited.stroke.gap = 0
            }
        }
        return edited.isValid ? edited : nil
    }

    private func publish() {
        guard let candidate, candidate != currentStyle else { return }
        var edited = object
        edited.style = candidate
        preview(edited)
    }

    private static func format(_ style: LayerStyle) -> [String] {
        [style.gradient.angle, style.stroke.width, style.stroke.dash, style.stroke.gap].map { String($0) }
    }
}
