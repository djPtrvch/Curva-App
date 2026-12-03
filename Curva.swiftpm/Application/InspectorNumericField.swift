import SwiftUI

struct InspectorNumericField<Key: Hashable>: View {
    let title: String
    @Binding var text: String
    let focus: FocusState<Key?>.Binding
    let key: Key
    let range: ClosedRange<Double>
    let defaultValue: Double
    var unit: String? = nil
    var fractionDigits = 1
    var sensitivity = 1.0
    var onReset: (() -> Void)? = nil
    var onScrubbing: (Bool) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @GestureState private var dragActive = false
    @State private var dragStart: Double?
    @State private var rejectedDrag = false

    var body: some View {
        let editing = focus.wrappedValue == key
        ZStack {
            HStack(spacing: 2) {
                TextField(title, text: $text.inspectorNumber(fractionDigits: fractionDigits))
                    .textFieldStyle(.plain)
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .focused(focus, equals: key)
                    .onSubmit { focus.wrappedValue = nil }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { reset() })
                suffix
            }
            .opacity(editing ? 1 : 0)
            .allowsHitTesting(editing)
            .accessibilityHidden(!editing)

            if !editing {
                display
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 8)
        .frame(width: 104, height: 36)
        .background(Color.primary.opacity(editing ? 0.1 : 0.06), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.4))
                .allowsHitTesting(false)
        }
        .onChange(of: dragActive) { _, active in
            if !active { finishScrub() }
        }
        .onDisappear { finishScrub() }
    }

    private var display: some View {
        let value = InspectorNumber.display(text, fractionDigits: fractionDigits)
        return HStack(spacing: 2) {
            Text(value).lineLimit(1)
            suffix
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .contentShape(Rectangle())
        .highPriorityGesture(TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { result in
            switch result {
            case .first: reset()
            case .second:
                if isEnabled { focus.wrappedValue = key }
            }
        })
        .simultaneousGesture(scrub)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(value + (unit ?? "")))
        .accessibilityHint("Swipe up or down to adjust. Use Edit Value or Reset to Default.")
        .accessibilityAdjustableAction { direction in
            guard isEnabled, let start = InspectorNumber.parse(text) else { return }
            switch direction {
            case .increment: update(from: start, translation: 1 / sensitivity)
            case .decrement: update(from: start, translation: -1 / sensitivity)
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text("Edit Value")) {
            if isEnabled { focus.wrappedValue = key }
        }
        .accessibilityAction(named: Text("Reset to Default")) { reset() }
    }

    @ViewBuilder
    private var suffix: some View {
        if let unit {
            Text(unit)
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    private func reset() {
        guard isEnabled else { return }
        if let onReset {
            onReset()
            return
        }
        focus.wrappedValue = nil
        let restored = fractionDigits == 0
            ? InspectorNumber.scrubbed(defaultValue, in: range, fractionDigits: 0)
            : String(min(range.upperBound, max(range.lowerBound, defaultValue)))
        if text != restored { text = restored }
    }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragActive) { _, active, _ in active = true }
            .onChanged { gesture in
                guard isEnabled, !rejectedDrag else { return }
                if dragStart == nil {
                    guard abs(gesture.translation.width) > abs(gesture.translation.height),
                          let start = InspectorNumber.parse(text) else {
                        rejectedDrag = true
                        return
                    }
                    focus.wrappedValue = nil
                    dragStart = start
                    onScrubbing(true)
                }
                if let dragStart { update(from: dragStart, translation: Double(gesture.translation.width)) }
            }
            .onEnded { _ in finishScrub() }
    }

    private func update(from start: Double, translation: Double) {
        let value = InspectorNumber.scrubbed(start + translation * sensitivity,
                                             in: range, fractionDigits: fractionDigits)
        if InspectorNumber.parse(text) != InspectorNumber.parse(value) { text = value }
    }

    private func finishScrub() {
        if dragStart != nil {
            dragStart = nil
            onScrubbing(false)
        }
        rejectedDrag = false
    }
}

struct InspectorSliderField: View {
    private enum Field: Hashable { case value }

    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let defaultValue: Double
    var step: Double? = nil
    var percent = false
    var accessibilityTitle: String? = nil
    var precisionDrag = false
    var onEditing: (Bool) -> Void

    @FocusState private var focus: Field?
    @State private var text = ""
    @State private var scrubbing = false
    @State private var sliding = false

    private var scale: Double { percent ? 100 : 1 }

    var body: some View {
        VStack(spacing: 6) {
            InspectorFieldRow(title: title) {
                InspectorNumericField(title: accessibilityTitle ?? title, text: $text, focus: $focus, key: .value,
                                      range: (range.lowerBound * scale)...(range.upperBound * scale),
                                      defaultValue: defaultValue * scale, unit: percent ? "%" : nil,
                                      onReset: resetValue) {
                    scrubbing = $0
                }
            }

            Group {
                if precisionDrag {
                    PrecisionAdjustmentSlider(title: accessibilityTitle ?? title, value: $value, range: range,
                                              step: step ?? 0.1, onEditing: slide, reset: resetValue)
                        .frame(height: 36)
                } else if let step {
                    Slider(value: $value, in: range, step: step, onEditingChanged: slide)
                } else {
                    Slider(value: $value, in: range, onEditingChanged: slide)
                }
            }
            .inspectorSliderLayout()
            .accessibilityLabel(accessibilityTitle ?? title)
        }
        .onChange(of: value, initial: true) { _, updated in
            if !matches(updated) { text = String(updated * scale) }
        }
        .onChange(of: text) { _, updated in
            guard let entered = InspectorNumber.parse(updated) else { return }
            let candidate = entered / scale
            if range.contains(candidate), abs(candidate - value) > 0.000_000_01 { value = candidate }
        }
        .onChange(of: focus != nil || scrubbing || sliding) { _, active in
            onEditing(active)
            if !active {
                Task { @MainActor in
                    if focus == nil, !scrubbing, !sliding, !matches(value) {
                        text = String(value * scale)
                    }
                }
            }
        }
        .onDisappear { onEditing(false) }
    }

    private func resetValue() {
        let restored = min(range.upperBound, max(range.lowerBound, defaultValue))
        value = restored
        text = String(restored * scale)
        focus = nil
    }

    private func slide(_ editing: Bool) {
        sliding = editing
        if editing { focus = nil }
    }

    private func matches(_ value: Double) -> Bool {
        guard let entered = InspectorNumber.parse(text) else { return false }
        return abs(entered / scale - value) < 0.000_000_01
    }
}
