import Foundation

enum LiveInspectorChecks {
    static func run() async -> ProbeResult {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CurvaLiveInspector-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)

        do {
            let empty = try await store.create(name: "Live Inspector")
            var document = empty.document
            let boardID = document.artboards[0].id
            var original = CanvasObject(kind: .text, x: 30, y: 20, width: 400, height: 180)
            original.text = TextSettings(content: "Before")
            document.artboards[0].objects.append(original)
            let baseline = try await store.save(document, over: empty)

            var first = original
            first.width = 550
            let intermediate = LiveLayerEdit(artboardID: boardID, object: first)
            var final = first
            final.width = 650
            final.text?.content = ""
            final.text?.fontFamily = "Georgia"
            final.text?.fontPostScriptName = "Georgia"
            final.text?.letterSpacing = -1.5
            final.text?.lineSpacing = 8.5
            final.style = LayerStyle(opacity: 0.42)
            let latest = LiveLayerEdit(artboardID: boardID, object: final)
            let storedDuringPreview = try await store.open(empty.id)
            let reverted = LiveLayerEdit(artboardID: boardID, object: original)
            guard intermediate.previewing(storedDuringPreview.document.artboards[0]).objects == [first],
                  storedDuringPreview.revision == baseline.revision,
                  storedDuringPreview.document.artboards[0].objects == [original],
                  reverted.applied(to: baseline.document) == nil,
                  InspectorNumber.parse(" 0,42 ") == 0.42,
                  InspectorNumber.parse("-") == nil,
                  InspectorNumber.parse("nan") == nil,
                  InspectorNumber.limitedInput(" -12,345 ") == "-12,3",
                  InspectorNumber.limitedInput("2.") == "2.",
                  InspectorNumber.limitedInput("2.3,4") == nil,
                  InspectorNumber.limitedInput("5.1", fractionDigits: 0) == nil,
                  InspectorNumber.display("12.345") == "12.3",
                  let target = latest.applied(to: baseline.document) else {
                return ProbeResult("Live inspector", false, "Preview changed the stored revision or invalid input was accepted.")
            }

            let committed = try await store.save(target, over: baseline)
            let reopened = try await store.open(empty.id)
            guard reopened.revision == committed.revision, reopened.document.artboards[0].objects == [final] else {
                return ProbeResult("Live inspector", false, "The final preview did not reopen as saved.")
            }
            let undone = try await store.save(baseline.document, over: committed)
            let redone = try await store.save(committed.document, over: undone)
            let passed = undone.document.artboards[0].objects == [original] && redone.document.artboards[0].objects == [final]
            return ProbeResult(
                "Live inspector", passed,
                "Intermediate previews left the stored revision intact. Empty text, font identity, and spacing reopened and round-tripped through undo and redo snapshots."
            )
        } catch {
            return ProbeResult("Live inspector", false, error.localizedDescription)
        }
    }
}

extension LiveInspectorChecks {
    static func numericScrub() -> ProbeResult {
        let decimal = InspectorNumber.scrubbed(-3.26, in: -100...100, fractionDigits: 1)
        let integer = InspectorNumber.scrubbed(13.8, in: 3...64, fractionDigits: 0)
        let maximum = InspectorNumber.scrubbed(80, in: 3...64, fractionDigits: 0)
        let minimum = InspectorNumber.scrubbed(-2, in: 1...3_000, fractionDigits: 1)
        let resolution = InspectorNumber.parse(decimal) == -3.3 && integer == "14"
        let limits = maximum == "64" && InspectorNumber.parse(minimum) == 1
        let limit = ShapeStroke.maximumWidth
        let wideStroke = ShapeStroke.maximumDrawingWidth == 400 && limit == 10_000
            && ShapeStroke(width: ShapeStroke.maximumDrawingWidth).isValid && ShapeStroke(width: limit).isValid
            && !ShapeStroke(width: limit + 1).isValid
        var shape = CanvasObject(kind: .rectangle, x: 10, y: 20, width: 110.25, height: 80.5)
        shape.width = 300
        shape.height = 400
        let sizes = shape.widthAtCreation == 110.25 && shape.heightAtCreation == 80.5
        return ProbeResult("Numeric inspector changes", resolution && limits && wideStroke && sizes,
                           "Decimal and integer resolution: \(resolution). Range limits: \(limits). 400 px drawing and legacy widths: \(wideStroke). Original size: \(sizes).")
    }
}
