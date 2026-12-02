import SwiftUI

enum ArtboardRequest: Identifiable {
    case new
    case edit(Artboard)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let board): board.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .new: "New Artboard"
        case .edit: "Artboard Settings"
        }
    }

    var existing: Artboard? {
        if case .edit(let board) = self { return board }
        return nil
    }
}

struct ArtboardSheet: View {
    let request: ArtboardRequest
    let onSave: (Artboard) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var width: String
    @State private var height: String
    @State private var background: ObjectColor?

    init(request: ArtboardRequest, number: Int, onSave: @escaping (Artboard) -> Void) {
        self.request = request
        self.onSave = onSave
        let board = request.existing
        _name = State(initialValue: board?.displayName ?? "Artboard \(number)")
        _width = State(initialValue: String(board?.width ?? 3_000))
        _height = State(initialValue: String(board?.height ?? 3_000))
        _background = State(initialValue: board?.background)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                LabeledContent("Width (px)") {
                    TextField("Width", text: $width)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Height (px)") {
                    TextField("Height", text: $height)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                Picker("Background", selection: $background) {
                    Text("Transparent").tag(nil as ObjectColor?)
                    ForEach(ObjectColor.allCases) { color in
                        Text(color.title).tag(Optional(color))
                    }
                }
                if size == nil {
                    Text("Use up to 16,384 px per side and 40 megapixels total.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(request.existing == nil ? "Create" : "Save", action: save)
                        .disabled(size == nil || (try? ProjectDocument.normalizedName(name)) == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var size: ProjectSize? {
        guard let w = Int(width.trimmingCharacters(in: .whitespacesAndNewlines)),
              let h = Int(height.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let dimensions = ProjectSize(width: w, height: h)
        return dimensions.isValid ? dimensions : nil
    }

    private func save() {
        guard let size, let title = try? ProjectDocument.normalizedName(name) else { return }
        var board = request.existing ?? Artboard(id: UUID(), width: size.width, height: size.height)
        board.name = title
        board.width = size.width
        board.height = size.height
        board.background = background
        dismiss()
        onSave(board)
    }
}
