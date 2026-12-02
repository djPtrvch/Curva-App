import SwiftUI

struct TextInspector: View {
    let settings: TextSettings
    let interaction: (Bool) -> Void
    let preview: (TextSettings) -> Void

    private enum Field: Hashable { case content, size }
    @State private var scrubbing = false
    @FocusState private var fieldFocus: Field?

    @State private var draft: TextSettings
    @State private var fontSize: String

    init(settings: TextSettings, interaction: @escaping (Bool) -> Void, preview: @escaping (TextSettings) -> Void) {
        self.settings = settings
        self.interaction = interaction
        self.preview = preview
        _draft = State(initialValue: settings)
        _fontSize = State(initialValue: String(settings.size))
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

            InspectorFieldRow(title: "Size") {
                InspectorNumericField(title: "Font size", text: $fontSize, focus: $fieldFocus,
                                      key: .size, range: 6...3_000, defaultValue: TextSettings().size) { scrubbing = $0 }
            }

            LabeledContent("Typeface") {
                Picker("Typeface", selection: $draft.typeface) {
                    ForEach(Typeface.allCases) { typeface in Text(typeface.rawValue).tag(typeface) }
                }
                .labelsHidden()
                .lineLimit(1)
                .layoutPriority(1)
            }
            alignmentControls
            InspectorToggleRow(title: "Bold", isOn: $draft.bold)
            InspectorToggleRow(title: "Italic", isOn: $draft.italic)
        }
        .onChange(of: draft) { _, _ in publish() }
        .onChange(of: fontSize) { _, _ in publish() }
        .onChange(of: settings) { _, updated in
            guard candidate != updated else { return }
            draft = updated
            fontSize = String(updated.size)
        }
        .onChange(of: fieldFocus != nil || scrubbing) { _, active in interaction(active) }
        .onDisappear { interaction(false) }
    }

    private var alignmentControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorHeading(title: "Text Alignment", symbol: EditorSymbols.textAlignment(.left))
            InspectorIconGrid {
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
        guard let size = InspectorNumber.parse(fontSize) else { return nil }
        var updated = draft
        updated.size = size
        return updated.isValid ? updated : nil
    }

    private func publish() {
        if let candidate, candidate != settings { preview(candidate) }
    }
}
