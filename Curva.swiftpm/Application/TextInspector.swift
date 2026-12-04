import SwiftUI
import UIKit

struct TextInspector: View {
    let settings: TextSettings
    let interaction: (Bool) -> Void
    let openFonts: () -> Void
    let preview: (TextSettings) -> Void

    private enum Field: Hashable { case content, size, letterSpacing, lineSpacing }
    @State private var scrubbing = false
    @FocusState private var fieldFocus: Field?

    @State private var draft: TextSettings
    @State private var fontSize: String
    @State private var letterSpacing: String
    @State private var lineSpacing: String

    init(settings: TextSettings, interaction: @escaping (Bool) -> Void,
         openFonts: @escaping () -> Void, preview: @escaping (TextSettings) -> Void) {
        self.settings = settings
        self.interaction = interaction
        self.openFonts = openFonts
        self.preview = preview
        _draft = State(initialValue: settings)
        _fontSize = State(initialValue: String(settings.size))
        _letterSpacing = State(initialValue: String(settings.letterSpacing ?? 0))
        _lineSpacing = State(initialValue: String(settings.lineSpacing ?? 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorHeading(title: "Text", symbol: "textformat", main: true)
            TextEditor(text: $draft.content)
                .focused($fieldFocus, equals: .content)
                .frame(height: 82)
                .accessibilityLabel("Text content")
                .padding(4)
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.secondary.opacity(0.4))
                        .allowsHitTesting(false)
                }

            numberField("Size", text: $fontSize, key: .size, range: TextSettings.sizeRange,
                        defaultValue: TextSettings().size)
            fontPicker
            numberField("Letter Spacing", text: $letterSpacing, key: .letterSpacing,
                        range: TextSettings.letterSpacingRange, defaultValue: 0)
            if settings.baseline == nil {
                numberField("Line Spacing", text: $lineSpacing, key: .lineSpacing,
                            range: TextSettings.lineSpacingRange, defaultValue: 0)
            }
            alignmentControls
            InspectorToggleRow(title: "Bold", isOn: $draft.bold)
            InspectorToggleRow(title: "Italic", isOn: $draft.italic)
        }
        .onChange(of: draft) { _, _ in publish() }
        .onChange(of: fontSize) { _, _ in publish() }
        .onChange(of: letterSpacing) { _, _ in publish() }
        .onChange(of: lineSpacing) { _, _ in publish() }
        .onChange(of: settings) { _, updated in
            guard candidate != updated else { return }
            draft = updated
            restoreNumbers(from: updated)
        }
        .onChange(of: fieldFocus != nil || scrubbing) { _, active in
            interaction(active)
            if !active, candidate == nil { restoreNumbers(from: settings) }
        }
        .onDisappear { interaction(false) }
    }

    private var fontPicker: some View {
        let name = draft.fontFamily ?? draft.typeface.rawValue
        return LabeledContent("Typeface") {
            Button {
                fieldFocus = nil
                openFonts()
            } label: {
                Label(name, systemImage: "chevron.up.chevron.down")
                    .lineLimit(1)
            }
            .accessibilityLabel("Typeface")
            .accessibilityValue(name)
        }
    }

    private func numberField(
        _ title: String, text: Binding<String>, key: Field, range: ClosedRange<Double>, defaultValue: Double
    ) -> some View {
        InspectorFieldRow(title: title) {
            InspectorNumericField(title: title, text: text, focus: $fieldFocus,
                                  key: key, range: range, defaultValue: defaultValue) { scrubbing = $0 }
        }
    }

    private func restoreNumbers(from value: TextSettings) {
        fontSize = String(value.size)
        letterSpacing = String(value.letterSpacing ?? 0)
        lineSpacing = String(value.lineSpacing ?? 0)
    }

    private var alignmentControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorHeading(title: "Text Alignment", symbol: EditorSymbols.textAlignment(.left))
            InspectorButtonRow {
                ForEach(TextParagraphAlignment.allCases) { alignment in
                    InspectorIconButton(title: alignment.rawValue, symbol: EditorSymbols.textAlignment(alignment),
                                        selected: draft.alignment == alignment) {
                        draft.alignment = alignment
                    }
                }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var candidate: TextSettings? {
        guard let size = InspectorNumber.parse(fontSize),
              let letters = InspectorNumber.parse(letterSpacing),
              let lines = InspectorNumber.parse(lineSpacing) else { return nil }
        var updated = draft
        updated.size = size
        updated.letterSpacing = letters == 0 ? nil : letters
        updated.lineSpacing = lines == 0 ? nil : lines
        return updated.isValid ? updated : nil
    }

    private func publish() {
        if let candidate, candidate != settings { preview(candidate) }
    }
}

struct TextFontPicker: UIViewControllerRepresentable {
    let select: (String, String) -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(select: select, cancel: cancel)
    }

    func makeUIViewController(context: Context) -> UIFontPickerViewController {
        let configuration = UIFontPickerViewController.Configuration()
        configuration.displayUsingSystemFont = false
        let picker = UIFontPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        picker.view.clipsToBounds = true
        return picker
    }

    func updateUIViewController(_ picker: UIFontPickerViewController, context: Context) {
        context.coordinator.select = select
        context.coordinator.cancel = cancel
    }

    @MainActor
    final class Coordinator: NSObject, UIFontPickerViewControllerDelegate {
        var select: (String, String) -> Void
        var cancel: () -> Void

        init(select: @escaping (String, String) -> Void, cancel: @escaping () -> Void) {
            self.select = select
            self.cancel = cancel
        }

        func fontPickerViewControllerDidPickFont(_ viewController: UIFontPickerViewController) {
            guard let descriptor = viewController.selectedFontDescriptor else { return }
            let font = UIFont(descriptor: descriptor, size: 0)
            select(font.familyName, font.fontName)
        }

        func fontPickerViewControllerDidCancel(_ viewController: UIFontPickerViewController) {
            cancel()
        }
    }
}
