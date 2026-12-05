import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DiagnosticsView: View {
    @State private var results: [ProbeResult] = []
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var photoResult: ProbeResult?
    @State private var tapCount = 0
    @State private var running = false
    @State private var importing = false
    @State private var exporting = false
    @State private var importResult: String?
    @State private var exportResult: String?
    @State private var exportedPNG: ProbePNG?

    var body: some View {
        NavigationStack {
            List {
                automaticChecks
                manualChecks
                ShareLink(item: report) {
                    Label("Share Report", systemImage: "square.and.arrow.up")
                }
            }
            .navigationTitle("Curva Diagnostics")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: photo) { await checkForeground(photo) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.png]) { result in
            importPNG(result)
        }
        .fileExporter(
            isPresented: $exporting,
            document: exportedPNG,
            contentType: .png,
            defaultFilename: "Curva-Stage0"
        ) { result in
            finishPNGExport(result)
        }
    }

    private var automaticChecks: some View {
        Section("Automatic Checks") {
            Text("iPadOS \(UIDevice.current.systemVersion)")
            Text(StageZeroChecks.swiftInfo)
            Button("Run Checks", action: runChecks)
                .disabled(running)
            if running { ProgressView() }
            ForEach(results) { result in resultRow(result) }
        }
    }

    private var manualChecks: some View {
        Section("Manual Checks") {
            TouchProbe(tapCount: $tapCount).frame(height: 48)
            PhotosPicker("Test Background Removal", selection: $photo, matching: .images)
            if let photoResult { resultRow(photoResult) }
            Button("Import Local PNG") { importing = true }
            Button("Export Test PNG") { exporting = true }
                .disabled(exportedPNG == nil)
            if let exportResult { Text(exportResult) }
            if let importResult { Text(importResult) }
        }
    }

    private var report: String {
        var lines: [String] = [
            "Curva · Stage 11 · Build 105",
            "iPadOS \(UIDevice.current.systemVersion)",
            StageZeroChecks.swiftInfo,
            "UIKit taps: \(tapCount)"
        ]
        lines.append(contentsOf: results.map(\.summary))
        if let photoResult { lines.append(photoResult.summary) }
        if let exportResult { lines.append(exportResult) }
        if let importResult { lines.append(importResult) }
        return lines.joined(separator: "\n")
    }

    private func checkForeground(_ photo: PhotosPickerItem?) async {
        guard let photo else { return }
        photoResult = nil
        do {
            guard let bytes = try await photo.loadTransferable(type: Data.self) else {
                photoResult = ProbeResult("Background removal", false, "No image data was provided.")
                return
            }
            let result = await Task.detached(priority: .userInitiated) {
                StageZeroChecks.foreground(in: bytes)
            }.value
            if !Task.isCancelled { photoResult = result }
        } catch {
            if !Task.isCancelled {
                photoResult = ProbeResult("Background removal", false, error.localizedDescription)
            }
        }
    }

    private func importPNG(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            Task {
                let inspection = await Task.detached(priority: .userInitiated) {
                    StageZeroChecks.inspectPNG(at: url)
                }.value
                importResult = inspection
            }
        case .failure(let error):
            importResult = "Import: \(error.localizedDescription)"
        }
    }

    private func finishPNGExport(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            exportResult = "PASS · Exported PNG"
        case .failure(let error):
            exportResult = "Export: \(error.localizedDescription)"
        }
    }

    private func resultRow(_ result: ProbeResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(
                result.name,
                systemImage: result.passed ? "checkmark.circle" : "xmark.circle"
            )
            Text(result.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func checkEditorSymbols() -> ProbeResult {
        var names: [String] = [EditorSymbols.importImage, ShapeKind.polygon.symbol]
        names.append(contentsOf: [EditorSymbols.artboards, EditorSymbols.nodes, EditorSymbols.pencil])
        names.append(contentsOf: [EditorSymbols.brush, EditorSymbols.eraser, EditorSymbols.knife])
        names.append(contentsOf: [
            EditorSymbols.removeDraftPoint, EditorSymbols.finishPath, EditorSymbols.closePath,
            EditorSymbols.deletePoint, EditorSymbols.convertToPath, EditorSymbols.boolean,
            EditorSymbols.cancel, EditorSymbols.clearSelection, EditorSymbols.outlineStroke, EditorSymbols.warp
        ])
        names.append(contentsOf: BooleanOperation.allCases.map { EditorSymbols.booleanOperation($0) })
        names.append(contentsOf: CanvasAlignment.allCases.map { EditorSymbols.alignment($0) })
        names.append(contentsOf: [
            EditorSymbols.hide, EditorSymbols.show, EditorSymbols.lock, EditorSymbols.unlock,
            EditorSymbols.sendBackward, EditorSymbols.bringForward, EditorSymbols.delete,
            EditorSymbols.flipHorizontal, EditorSymbols.flipVertical, "scissors", "doc.on.clipboard",
            "circle.lefthalf.filled", "lasso", "wand.and.stars"
        ])
        names.append(contentsOf: TextParagraphAlignment.allCases.map { EditorSymbols.textAlignment($0) })
        let missing = names.filter { UIImage(systemName: $0) == nil }
        let detail = missing.isEmpty
            ? "Artboards, Pencil, Brush, Eraser, Nodes, Import, Align, Flip, Text Alignment, Polygon, and object command symbols are available."
            : "Missing: \(missing.joined(separator: ", "))."
        return ProbeResult("Editor SF Symbols", missing.isEmpty, detail)
    }

    private func checkAdjustmentSensitivity() -> ProbeResult {
        let normal = PrecisionAdjustmentSlider.movementGain(verticalOffset: 0)
        let near = PrecisionAdjustmentSlider.movementGain(verticalOffset: 26)
        let far = PrecisionAdjustmentSlider.movementGain(verticalOffset: 58)
        let below = PrecisionAdjustmentSlider.movementGain(verticalOffset: -58)
        let valid = normal == 1 && near == 0.5 && far == 0.25 && below == far
        return ProbeResult("Image adjustment drag sensitivity", valid,
                           "At track: \(normal). Near: \(near). Far: \(far). Below: \(below).")
    }

    private func runChecks() {
        guard !running else { return }
        running = true
        Task { await collectChecks() }
    }

    private func collectChecks() async {
        defer { running = false }
        let output = await Task.detached(priority: .userInitiated) {
            StageZeroChecks.run()
        }.value
        var checks: [ProbeResult] = output.results
        checks.append(await ProjectStore.checkRecovery())
        checks.append(await ProjectStore.checkNameConflicts())
        checks.append(CanvasChecks.geometry())
        checks.append(CanvasChecks.selectionHits())
        checks.append(ShapeHandleChecks.run())
        checks.append(ShapeHandleChecks.checkArtboardResizeSnapping())
        checks.append(VectorPathChecks.run())
        checks.append(VectorPathChecks.editing())
        checks.append(VectorPathChecks.pencil())
        checks.append(VectorPathChecks.brush())
        checks.append(VectorPathChecks.decoratedStrokes())
        checks.append(VectorPathChecks.brushProfilesAndCaps())
        checks.append(VectorPathChecks.eraser())
        checks.append(BooleanGeometryChecks.run())
        checks.append(StrokeOutlineChecks.run())
        checks.append(ArrowClearanceChecks.run())
        checks.append(KnifeChecks.run())
        checks.append(PathWarpChecks.run())
        checks.append(TextCurveChecks.run())
        checks.append(TextCurveChecks.insideShape())
        checks.append(TextCurveChecks.fitTextFrame())
        checks.append(TextCurveChecks.growTextFrame())
        checks.append(TextCurveChecks.conversion())
        checks.append(TextCurveChecks.strokePlacement())
        checks.append(CanvasSurface.checkWarpPreviewHandoff())
        checks.append(CanvasChecks.migration())
        let rasterResults = await RasterChecks.run()
        checks.append(contentsOf: rasterResults)
        checks.append(ContentView.checkRasterSelectionHistory())
        checks.append(await CoverChecks.run())
        checks.append(await ArtboardChecks.run())
        checks.append(await LiveInspectorChecks.run())
        checks.append(LiveInspectorChecks.numericScrub())
        checks.append(await LayerChecks.run())
        checks.append(await CanvasAidChecks.run())
        let appearanceResults = await Task.detached {
            let blend = AppearanceChecks.blends()
            let effects = AppearanceChecks.effectsAndStroke()
            let stops = AppearanceChecks.gradientStops()
            let text = AppearanceChecks.textAppearance()
            return [blend, effects, stops, text]
        }.value
        checks.append(contentsOf: appearanceResults)
        checks.append(checkEditorSymbols())
        checks.append(checkAdjustmentSensitivity())
        results = checks
        if let png = output.png {
            exportedPNG = ProbePNG(data: png)
        } else {
            exportedPNG = nil
        }
    }

}

private struct ProbePNG: FileDocument {
    static let readableContentTypes: [UTType] = [.png]
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct TouchProbe: UIViewRepresentable {
    @Binding var tapCount: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(tapCount: $tapCount)
    }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.tapCount = $tapCount
        button.setTitle("UIKit Touch Probe · \(tapCount)", for: .normal)
    }

    final class Coordinator: NSObject {
        var tapCount: Binding<Int>

        init(tapCount: Binding<Int>) {
            self.tapCount = tapCount
        }

        @MainActor @objc func tapped() {
            tapCount.wrappedValue += 1
        }
    }
}
