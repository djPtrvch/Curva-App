import CoreGraphics
import Foundation

@MainActor
final class CanvasRasterPreviews {
    private struct Request: Equatable, Sendable {
        let layerID: UUID
        let reference: RasterReference
        let source: CGImage

        static func == (left: Self, right: Self) -> Bool {
            left.layerID == right.layerID && left.source === right.source
                && left.reference.id == right.reference.id
                && left.reference.adjustments == right.reference.adjustments
        }
    }

    private struct Result {
        let request: Request
        let image: CGImage?
    }

    private var requests: [Request] = []
    private var completed: [UUID: Result] = [:]
    private var rendering = false
    private var redraw: (() -> Void)?

    func update(artboard: Artboard, images: [UUID: CGImage], redraw: @escaping () -> Void) {
        self.redraw = redraw
        requests = artboard.objects.compactMap { layer in
            guard var reference = layer.raster, let source = images[reference.id],
                  let settings = reference.adjustments?.renderingSettings,
                  !settings.bypassed, !settings.isNeutral else { return nil }
            reference.adjustments = settings
            return Request(layerID: layer.id, reference: reference, source: source)
        }
        let visibleIDs = Set(requests.map(\.layerID))
        completed = completed.filter { visibleIDs.contains($0.key) }
        renderNext()
    }

    func image(_ layerID: UUID, _ reference: RasterReference, _ source: CGImage) -> CGImage {
        guard let settings = reference.adjustments?.renderingSettings, !settings.bypassed, !settings.isNeutral,
              let previous = completed[layerID], previous.request.source === source else { return source }
        return previous.image ?? source
    }

    private func renderNext() {
        guard !rendering,
              let request = requests.first(where: { completed[$0.layerID]?.request != $0 }) else { return }
        rendering = true
        Task { [weak self] in
            let bitmap = await Task.detached(priority: .userInitiated) {
                try? RasterAdjustmentRenderer.render(request.source, reference: request.reference)
            }.value
            self?.finish(request, image: bitmap)
        }
    }

    private func finish(_ request: Request, image: CGImage?) {
        rendering = false
        if requests.contains(request) {
            let previous = completed[request.layerID]?.image
            completed[request.layerID] = Result(request: request, image: image ?? previous)
            if image != nil { redraw?() }
        }
        renderNext()
    }
}
