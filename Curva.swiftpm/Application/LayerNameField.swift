import SwiftUI

struct LayerNameField: View {
    let save: (String) -> Void
    let cancel: () -> Void
    @State private var name: String
    @FocusState private var focused: Bool

    init(name: String, save: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        _name = State(initialValue: name)
        self.save = save
        self.cancel = cancel
    }

    var body: some View {
        HStack(spacing: 4) {
            TextField("Layer Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(commit)
                .submitLabel(.done)
                .layoutPriority(1)
            Button("Confirm Name", systemImage: "checkmark", action: commit)
                .labelStyle(.iconOnly)
                .frame(width: 36, height: 44)
                .disabled(validName == nil)
            Button("Cancel Rename", systemImage: "xmark", action: cancel)
                .labelStyle(.iconOnly)
                .frame(width: 36, height: 44)
                .keyboardShortcut(.cancelAction)
        }
        .task { focused = true }
    }

    private var validName: String? { try? ProjectDocument.normalizedName(name) }

    private func commit() {
        guard let validName else { return }
        focused = false
        save(validName)
    }
}
