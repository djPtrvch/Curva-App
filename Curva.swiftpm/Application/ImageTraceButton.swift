import SwiftUI

struct ImageTraceButton: View {
    let object: CanvasObject
    let reference: RasterReference
    let originalURL: (RasterReference) async -> URL
    let apply: ([TraceFill]) -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var running = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 8) {
            Button("Image Trace") { message = nil; running = true }
                .buttonStyle(InspectorButtonStyle())
                .disabled(running)
            if running { ProgressView() }
            if let message { Text(message).font(.footnote) }
        }
        .onChange(of: object) { _, _ in running = false; message = nil }
        .onChange(of: enabled) { _, value in if !value { running = false } }
        .task(id: running) {
            guard running else { return }
            let url = await originalURL(reference)
            let worker = Task.detached(priority: .userInitiated) {
                try ImageTrace.fills(url: url, reference: reference)
            }
            do {
                let fills = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                apply(fills)
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
            running = false
        }
    }
}
