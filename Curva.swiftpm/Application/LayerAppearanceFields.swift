import SwiftUI
import UIKit

struct RGBAColorPicker: View {
    let title: String
    @Binding var value: RGBA

    var body: some View {
        ColorPicker(title, selection: Binding(
            get: { Color(cgColor: value.cgColor) },
            set: { selected in
                guard let converted = UIColor(selected).cgColor.converted(
                    to: SceneRenderer.colorSpace, intent: .relativeColorimetric, options: nil
                ), let components = converted.components, components.count == 4 else { return }
                let color = components.map { min(1, max(0, Double($0))) }
                value = RGBA(red: color[0], green: color[1], blue: color[2], alpha: color[3])
            }
        ), supportsOpacity: true)
    }
}

struct InspectorColorField: View {
    let title: String
    @Binding var value: RGBA
    var onEditing: (Bool) -> Void
    @AppStorage(InspectorSettings.showHEXKey) private var showHEX = false
    @State private var hex = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 4) {
            RGBAColorPicker(title: title, value: $value)
            if showHEX {
                LabeledContent("HEX") {
                    TextField("RRGGBBAA", text: Binding(get: { hex }, set: { input in
                        hex = input
                        if let color = RGBA(hex: input, alpha: value.alpha), color != value { value = color }
                    }))
                        .focused($focused)
                        .onSubmit { focused = false }
                        .font(.footnote.monospaced())
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 104)
                }
            }
        }
        .onChange(of: focused) { _, editing in onEditing(editing) }
        .onDisappear { onEditing(false) }
        .onChange(of: showHEX) { _, visible in
            if !visible { focused = false }
        }
        .onChange(of: value, initial: true) { _, color in
            if RGBA(hex: hex, alpha: color.alpha) != color { hex = color.hex }
        }
    }
}

struct LayerEffectFields: View {
    @Binding var style: LayerStyle
    let interaction: (InspectorInteraction, Bool) -> Void

    private var effects: LayerEffects { style.effects ?? LayerEffects() }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                slider("Gaussian Blur", in: 0...300, binding: effectValue(\.blur))
                InspectorToggleRow(title: "Shadow", isOn: Binding(
                    get: { effects.shadow != nil },
                    set: { enabled in
                        var revised = effects
                        revised.shadow = enabled ? ShadowStyle() : nil
                        style.effects = revised
                    }
                ))
                if effects.shadow != nil {
                    InspectorColorField(title: "Shadow Color", value: shadowValue(\.color),
                                        onEditing: { interaction(.appearanceColor, $0) })
                    slider("Shadow Opacity", in: 0...1, defaultValue: ShadowStyle().opacity,
                           step: 0.01, percent: true, binding: shadowValue(\.opacity))
                    slider("Offset X", in: -1_000...1_000, defaultValue: ShadowStyle().x, binding: shadowValue(\.x))
                    slider("Offset Y", in: -1_000...1_000, defaultValue: ShadowStyle().y, binding: shadowValue(\.y))
                    slider("Shadow Blur", in: 0...300, defaultValue: ShadowStyle().blur, binding: shadowValue(\.blur))
                }
                LabeledContent("Mask") {
                    Picker("Mask", selection: $style.mask) {
                        Text("None").tag(nil as LayerMask?)
                        ForEach(LayerMask.allCases) { mask in Text(mask.rawValue).tag(Optional(mask)) }
                    }
                    .labelsHidden()
                }
            }
            .padding(.top, 8)
        } label: {
            InspectorHeading(title: "Effects", symbol: "sparkles")
        }
        .onDisappear { interaction(.effectSlider, false) }
    }

    private func slider(_ title: String, in range: ClosedRange<Double>, defaultValue: Double = 0,
                        step: Double = 1, percent: Bool = false, binding: Binding<Double>) -> some View {
        InspectorSliderField(title: title, value: binding, range: range, defaultValue: defaultValue, step: step, percent: percent) {
            interaction(.effectSlider, $0)
        }
    }

    private func effectValue(_ field: WritableKeyPath<LayerEffects, Double>) -> Binding<Double> {
        Binding(get: { effects[keyPath: field] }, set: { value in
            var updated = effects
            updated[keyPath: field] = value
            style.effects = updated
        })
    }

    private func shadowValue<Value>(_ field: WritableKeyPath<ShadowStyle, Value>) -> Binding<Value> {
        Binding(get: { (effects.shadow ?? ShadowStyle())[keyPath: field] }, set: { value in
            var updated = effects
            guard var shadow = updated.shadow else { return }
            shadow[keyPath: field] = value
            updated.shadow = shadow
            style.effects = updated
        })
    }
}
