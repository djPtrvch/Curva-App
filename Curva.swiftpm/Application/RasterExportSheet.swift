import SwiftUI
import UniformTypeIdentifiers

struct RasterExportSheet: View {
    let artboard: Artboard
    let projectID: UUID
    let name: String
    let store: ProjectStore

    @Environment(\.dismiss) private var dismiss
    @State private var options: RasterExportOptions
    @State private var url: URL?
    @State private var exporting = false
    @State private var presentingFiles = false
    @State private var message: String?

    init(artboard: Artboard, projectID: UUID, name: String, store: ProjectStore) {
        self.artboard = artboard
        self.projectID = projectID
        self.name = name
        self.store = store
        _options = State(initialValue: RasterExportOptions(
            transparent: artboard.background == nil,
            background: artboard.background ?? .white
        ))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Settings") {
                    Picker("Format", selection: $options.format) {
                        ForEach(RasterFormat.allCases) { format in
                            Text(format.rawValue).tag(format)
                        }
                    }
                    Picker("Scale", selection: $options.scale) {
                        Text("½×").tag(0.5)
                        Text("1×").tag(1.0)
                        Text("2×").tag(2.0)
                    }
                    if options.format == .png {
                        Toggle("Transparent background", isOn: $options.transparent)
                    }
                    if options.format == .jpeg || !options.transparent {
                        Picker("Background", selection: $options.background) {
                            ForEach(ObjectColor.allCases) { color in
                                Text(color.title).tag(color)
                            }
                        }
                    }
                    if let dimensions = try? options.dimensions(of: artboard) {
                        Text("\(dimensions.width) × \(dimensions.height) px")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("This scale exceeds the export size limit.")
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(exporting)

                Section {
                    Button("Prepare Export", action: prepare)
                        .disabled(exporting || (try? options.dimensions(of: artboard)) == nil)
                    if exporting {
                        ProgressView("Rendering artwork")
                    }
                    if let url {
                        Button("Save to Files") { presentingFiles = true }
                        ShareLink(item: url) {
                            Label("Share File", systemImage: "square.and.arrow.up")
                        }
                    }
                    if let message {
                        Text(message).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Export")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(exporting)
                }
            }
        }
        .interactiveDismissDisabled(exporting)
        .onChange(of: options) { _, _ in
            url = nil
            message = nil
        }
        .fileExporter(
            isPresented: $presentingFiles,
            document: url.map { RasterExportFile(url: $0) },
            contentType: options.format.contentType,
            defaultFilename: url?.deletingPathExtension().lastPathComponent ?? "Artwork"
        ) { result in
            switch result {
            case .success: message = "Saved to Files."
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    private func prepare() {
        guard !exporting else { return }
        let settings = options
        let board = artboard
        let fileName = name
        url = nil
        message = nil
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let folder = await store.assetFolder(for: projectID)
                url = try await Task.detached(priority: .userInitiated) {
                    try RasterIO.export(board, from: folder, options: settings, name: fileName)
                }.value
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

private struct RasterExportFile: FileDocument {
    static let readableContentTypes: [UTType] = [.png, .jpeg]
    let url: URL

    init(url: URL) {
        self.url = url
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw RasterError.invalidImage }
        let type = configuration.contentType == .png ? RasterFormat.png : .jpeg
        let name = "CurvaRead-\(UUID().uuidString).\(type.fileExtension)"
        url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: url, options: .immediate)
    }
}
