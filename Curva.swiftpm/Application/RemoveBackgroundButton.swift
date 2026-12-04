import SwiftUI

struct RemoveBackgroundButton: View {
    let image: CGImage
    let object: CanvasObject
    @Environment(\.isEnabled) private var enabled
    let apply: (Data) -> Void
    @State private var running = false
    @State private var message: String?

    var body: some View {
        Button(running ? "Removing Background…" : "Remove Background") {
            message = nil
            running = true
        }
        .buttonStyle(InspectorButtonStyle())
        .disabled(running)
        .onChange(of: object) { _, _ in running = false }
        .onChange(of: enabled) { _, enabled in if !enabled { running = false } }
        .task(id: running) {
            guard running else { return }
            do {
                let data = try await Task.detached(priority: .userInitiated) { [image] in
                    try ForegroundMask.generate(for: image)
                }.value
                guard !Task.isCancelled else { return }
                if let data { apply(data) }
                else { message = "No foreground found." }
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            running = false
        }
        if let message { Text(message).font(.footnote) }
    }
}
