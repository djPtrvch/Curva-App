import SwiftUI

struct InspectorHeading: View {
    let title: String
    let symbol: String
    var main = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
        }
        .font(main ? .headline : .subheadline.weight(.semibold))
        .foregroundStyle(main ? CurvaTheme.accent : Color.primary)
        .accessibilityAddTraits(.isHeader)
    }
}

struct InspectorButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        return configuration.label
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .background(Color.primary.opacity(selected || configuration.isPressed ? 0.20 : 0.09), in: shape)
            .overlay {
                shape.strokeBorder(Color.primary.opacity(selected ? 0.56 : 0.18))
                    .allowsHitTesting(false)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
    }
}

struct InspectorDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    configuration.label
                    Spacer(minLength: 0)
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 18)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")

            if configuration.isExpanded {
                configuration.content
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InspectorIconGrid<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 4)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6, content: content)
    }
}

struct InspectorIconButton: View {
    let title: String
    let symbol: String
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 24, height: 24)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(InspectorButtonStyle(selected: selected))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }
}

struct InspectorToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.primary)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Color(white: 0.47))
                .fixedSize(horizontal: true, vertical: true)
                .padding(.trailing, 4)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

extension View {
    func inspectorSliderLayout() -> some View {
        tint(Color(white: 0.59))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 36)
    }
}

extension Binding where Value == String {
    func inspectorNumber(fractionDigits: Int = 1) -> Binding<String> {
        Binding(get: {
            InspectorNumber.display(wrappedValue, fractionDigits: fractionDigits)
        }, set: { input in
            if let limited = InspectorNumber.limitedInput(input, fractionDigits: fractionDigits) {
                wrappedValue = limited
            }
        })
    }
}

struct InspectorFieldRow<Value: View>: View {
    let title: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            value().layoutPriority(1)
        }
        .frame(minHeight: 36)
    }
}
