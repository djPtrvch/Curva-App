import SwiftUI

struct StyleInspector: View {
    let object: CanvasObject
    let interaction: (InspectorInteraction, Bool) -> Void
    let preview: (CanvasObject) -> Void
    let showGradientVector: () -> Void
    @State private var expanded = true
    @State private var draft: LayerStyle
    @State private var preferredGradient: FillMode
    @State private var numbers: [String]
    @State private var usesDashes: Bool
    @State private var scrubbing = false
    @State private var showingProfileChoices = false
    @FocusState private var fieldFocus: Int?

    init(
        object: CanvasObject, interaction: @escaping (InspectorInteraction, Bool) -> Void,
        preview: @escaping (CanvasObject) -> Void, showGradientVector: @escaping () -> Void
    ) {
        self.object = object
        self.interaction = interaction
        self.preview = preview
        self.showGradientVector = showGradientVector
        let style = object.style ?? .fallback(for: object)
        _draft = State(initialValue: style)
        _preferredGradient = State(initialValue: style.fill == .radial ? .radial : .linear)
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
        .onChange(of: draft.fill) { _, mode in
            if mode == .linear || mode == .radial { preferredGradient = mode }
        }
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
        }
    }

    private enum FillCategory: Hashable {
        case solid, gradient
    }

    private var fillCategory: Binding<FillCategory?> {
        Binding(
            get: {
                if draft.fill == .solid { return .solid }
                return draft.fill.gradientFill ? .gradient : nil
            },
            set: { category in
                switch category {
                case .solid: draft.fill = .solid
                case .gradient:
                    if !draft.fill.gradientFill {
                        draft.fill = preferredGradient
                        showGradientVector()
                    }
                case nil: break
                }
            }
        )
    }

    private var fillOptions: some View {
        section("Fill", icon: "paintpalette") {
            Picker("Fill Type", selection: fillCategory) {
                Text("Solid").tag(Optional(FillCategory.solid))
                Text("Gradient").tag(Optional(FillCategory.gradient))
            }
            .pickerStyle(.segmented)

            if draft.fill == .solid {
                colorPicker("Fill Color", selection: $draft.customFill, fallback: object.color)
            } else if draft.fill.gradientFill {
                HStack(spacing: 8) {
                    gradientTypeButton(.linear, title: "Linear")
                    gradientTypeButton(.radial, title: "Radial")
                }
                if draft.fill == .angular {
                    Text("Saved angular gradient")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    GradientStopFields(gradient: $draft.gradient, interaction: interaction)
                }
            } else {
                Text("Saved without a fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func gradientTypeButton(_ mode: FillMode, title: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        let selected = draft.fill == mode
        return Button {
            draft.fill = mode
            showGradientVector()
        } label: {
            VStack(spacing: 4) {
                gradientTypePreview(mode)
                    .frame(height: 32)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(selected ? Color(uiColor: CurvaTheme.orange) : Color.primary.opacity(0.2),
                                           lineWidth: selected ? 2 : 1)
                    }
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func gradientTypePreview(_ mode: FillMode) -> some View {
        let light = Color(white: 0.64)
        let dark = Color(white: 0.25)
        if mode == .radial {
            RadialGradient(colors: [light, dark], center: .center, startRadius: 0, endRadius: 52)
        } else {
            LinearGradient(colors: [dark, light], startPoint: .top, endPoint: .bottom)
        }
    }

    private var strokeOptions: some View {
        section("Stroke", icon: "pencil.tip") {
            colorPicker("Stroke Color", selection: $draft.stroke.customColor, fallback: draft.stroke.color)
            numberField("Width", index: 0)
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
            strokeJoinPicker
            InspectorToggleRow(title: "Dashed", isOn: dashed)
            if usesDashes {
                numberField("Dash Length", index: 1)
                numberField("Gap Length", index: 2)
                if !object.isOpenPath {
                    dashCapPicker
                }
            }
        }
    }

    private var strokeJoinPicker: some View {
        let join = Binding(
            get: { draft.stroke.join ?? .round },
            set: { draft.stroke.join = $0 }
        )
        return LabeledContent("Join") {
            Picker("Join", selection: join) {
                ForEach(StrokeJoin.allCases) { option in Text(option.rawValue).tag(option) }
            }
            .labelsHidden()
        }
    }

    private var dashCapPicker: some View {
        let cap = Binding(
            get: { draft.stroke.startCap },
            set: {
                draft.stroke.cap = $0
                draft.stroke.startMarker = nil
            }
        )
        return LabeledContent("Dash Cap") {
            Picker("Dash Cap", selection: cap) {
                ForEach(StrokeCap.allCases) { option in Text(option.rawValue).tag(option) }
            }
            .labelsHidden()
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
                    for index in 1...2 {
                        let length = InspectorNumber.parse(numbers[index]) ?? 0
                        if length <= 0 || length > 3_000 {
                            numbers[index] = "24"
                        }
                    }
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

    private func numberField(_ title: String, index: Int) -> some View {
        InspectorFieldRow(title: title) {
            let limits: ClosedRange<Double> = switch index {
            case 0: 0...ShapeStroke.maximumWidth
            default: 0.1...3_000
            }
            let defaults = [LayerStyle.fallback(for: object).stroke.width, 24, 24]
            InspectorNumericField(title: title, text: $numbers[index], focus: $fieldFocus,
                                  key: index, range: limits, defaultValue: defaults[index]) { scrubbing = $0 }
        }
    }

    private var candidate: LayerStyle? {
        var edited = draft
        if object.kind != .image && object.kind != .text && object.kind != .group {
            guard let width = InspectorNumber.parse(numbers[0]) else { return nil }
            edited.stroke.width = width
            if usesDashes {
                guard let dash = InspectorNumber.parse(numbers[1]), dash > 0,
                      let gap = InspectorNumber.parse(numbers[2]), gap > 0 else { return nil }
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
        [style.stroke.width, style.stroke.dash, style.stroke.gap].map { String($0) }
    }
}
