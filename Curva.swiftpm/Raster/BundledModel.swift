import Foundation

enum BundledModel {
    static func locate(in root: URL) throws -> URL {
        let fm = FileManager.default
        let children = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles])
        let roots = [root] + children.filter { $0.pathExtension == "bundle" || $0.pathExtension == "resources" }
            .flatMap { [$0, Bundle(url: $0)?.resourceURL].compactMap { $0 } }
        for directory in roots {
            for location in [directory, directory.appendingPathComponent("Resources")] {
                for ext in ["mlmodelc", "mlpackage"] {
                    let url = location.appendingPathComponent("BiRefNetLite").appendingPathExtension(ext)
                    var isDirectory: ObjCBool = false
                    if fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                        return url
                    }
                }
            }
        }
        throw NSError(domain: "Curva.BackgroundRemoval", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "The bundled BiRefNet Lite model could not be found."
        ])
    }
}
