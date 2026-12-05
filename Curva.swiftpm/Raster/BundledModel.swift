import Foundation

enum BundledModel {
    static func withPackage<T>(in root: URL, perform: (URL) throws -> T) throws -> T {
        let fm = FileManager.default
        let children = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles])
        let roots = [root] + children.filter { $0.pathExtension == "bundle" || $0.pathExtension == "resources" }
            .flatMap { [$0, Bundle(url: $0)?.resourceURL].compactMap { $0 } }
        for directory in roots {
            for location in [directory, directory.appendingPathComponent("Resources")] {
                let files = [("manifest", "Manifest.json"), ("graph", "Data/com.apple.CoreML/model.mlmodel"),
                             ("weights", "Data/com.apple.CoreML/weights/weight.bin")]
                func source(_ name: String) -> URL { location.appendingPathComponent("BiRefNet-" + name + ".dat") }
                guard files.allSatisfy({ fm.isReadableFile(atPath: source($0.0).path) }) else { continue }
                let package = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mlpackage")
                defer { try? fm.removeItem(at: package) }
                try fm.createDirectory(at: package.appendingPathComponent("Data/com.apple.CoreML/weights"),
                                       withIntermediateDirectories: true)
                for (name,path) in files { try fm.copyItem(at: source(name), to: package.appendingPathComponent(path)) }
                return try perform(package)
            }
        }
        throw NSError(domain: "Curva.BackgroundRemoval", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "The bundled BiRefNet Lite model could not be found."
        ])
    }
}
