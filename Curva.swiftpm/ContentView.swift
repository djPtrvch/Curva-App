import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var results: [ProbeResult] = []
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
                Section {
                    Text("iPadOS \(UIDevice.current.systemVersion)")
                    Text(StageZeroChecks.swiftInfo)
                    Button("Run Checks") {
                        runChecks()
                    }
                    .disabled(running)
                    if running {
                        ProgressView()
                    }
                    ForEach(results) { result in
                        resultRow(result)
                    }
                } header: {
                    Text("Stage 0")
                }

                Section("Manual Checks") {
                    TouchProbe(tapCount: $tapCount)
                        .frame(height: 48)
                    PhotosPicker("Pick Photo for Vision", selection: $photo, matching: .images)
                    if let photoResult {
                        resultRow(photoResult)
                    }
                    Button("Import Local PNG") {
                        importing = true
                    }
                    Button("Export Test PNG") {
                        exporting = true
                    }
                    .disabled(exportedPNG == nil)
                    if let exportResult {
                        Text(exportResult)
                    }
                    if let importResult {
                        Text(importResult)
                    }
                }

                Section {
                    ShareLink(item: report) {
                        Label("Share Report", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .navigationTitle("Curva Diagnostics")
        }
        .preferredColorScheme(.dark)
        .task(id: photo) {
            guard let photo else {
                return
            }
            photoResult = nil
            do {
                guard let bytes = try await photo.loadTransferable(type: Data.self) else {
                    photoResult = ProbeResult("Vision foreground", false, "No image data was provided.")
                    return
                }
                let result = await Task.detached(priority: .userInitiated) {
                    StageZeroChecks.foreground(in: bytes)
                }.value
                if !Task.isCancelled {
                    photoResult = result
                }
            } catch {
                if !Task.isCancelled {
                    photoResult = ProbeResult("Vision foreground", false, error.localizedDescription)
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.png]) { result in
            switch result {
            case .success(let url):
                Task {
                    importResult = await Task.detached(priority: .userInitiated) {
                        StageZeroChecks.inspectPNG(at: url)
                    }.value
                }
            case .failure(let error):
                importResult = "Import: \(error.localizedDescription)"
            }
        }
        .fileExporter(
            isPresented: $exporting,
            document: exportedPNG,
            contentType: .png,
            defaultFilename: "Curva-Stage0"
        ) { result in
            switch result {
            case .success:
                exportResult = "PASS · Exported PNG"
            case .failure(let error):
                exportResult = "Export: \(error.localizedDescription)"
            }
        }
    }

    private var report: String {
        let details = [
            "Curva Stage 0 · Probe 1",
            "iPadOS \(UIDevice.current.systemVersion)",
            StageZeroChecks.swiftInfo,
            "UIKit taps: \(tapCount)"
        ]
        let checkResults = results.map(\.summary)
        let manualResults = [photoResult?.summary, exportResult, importResult].compactMap { $0 }
        return (details + checkResults + manualResults).joined(separator: "\n")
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

    private func runChecks() {
        running = true
        Task {
            let output = await Task.detached(priority: .userInitiated) {
                StageZeroChecks.run()
            }.value
            results = output.results
            exportedPNG = output.png.map { ProbePNG(data: $0) }
            running = false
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
