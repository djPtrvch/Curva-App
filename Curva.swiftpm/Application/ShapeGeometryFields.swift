import Foundation
import SwiftUI

struct ShapeGeometryFields: View {
    private enum Field: Hashable {
        case sides, sharedRadius, rectangleCorner(RectangleCorner), polygonCorner(Int)
    }

    let object: CanvasObject
    let interaction: (Bool) -> Void
    let preview: (CanvasObject) -> Void

    @State private var drafts: [Field: String] = [:]
    @State private var scrubbing = false
    @FocusState private var focus: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let polygon = object.polygon {
                InspectorHeading(title: "Polygon", symbol: object.kind.symbol)
                polygonSides(polygon)
            }

            InspectorHeading(title: "Corner Radius (px)", symbol: "rectangle.roundedtop")
                .padding(.top, object.kind == .polygon ? 6 : 0)
            InspectorToggleRow(title: "Link Corners", isOn: Binding(get: { linked }, set: setLinked))
            cornerFields
        }
        .onChange(of: focus) { prior, _ in
            if let prior { drafts[prior] = nil }
        }
        .onChange(of: focus != nil || scrubbing) { _, active in interaction(active) }
        .onChange(of: scrubbing) { _, active in
            if !active { drafts.removeAll() }
        }
        .onDisappear { interaction(false) }
    }

    private var linked: Bool {
        if let polygon = object.polygon { return polygon.individualRadii == nil }
        return object.uniformCornerRadius != nil
    }

    private func setLinked(_ linked: Bool) {
        focus = nil
        drafts.removeAll()
        var edited = object
        if var polygon = edited.polygon {
            polygon.linkCorners(linked)
            edited.polygon = polygon
        } else {
            edited.linkRectangleCorners(linked)
        }
        publish(edited)
    }

    private func polygonSides(_ polygon: PolygonSettings) -> some View {
        field("Corners (3–64)", key: .sides, value: String(polygon.sides)) { input in
            guard let count = Int(input.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
            var updated = polygon
            updated.setSides(count)
            var edited = object
            edited.polygon = updated
            publish(edited)
        }
    }

    @ViewBuilder
    private var cornerFields: some View {
        if let polygon = object.polygon {
            if let radii = polygon.individualRadii {
                ForEach(radii.indices, id: \.self) { index in
                    polygonRadius("Corner \(index + 1)", key: .polygonCorner(index), value: radii[index], polygon: polygon)
                }
            } else {
                polygonRadius("Radius", key: .sharedRadius, value: polygon.cornerRadius, polygon: polygon)
            }
        } else if let radius = object.uniformCornerRadius {
            rectangleRadius("Radius", key: .sharedRadius, value: radius, corner: .topLeft)
        } else {
            let radii = object.rectangleRadii
            ForEach(RectangleCorner.allCases, id: \.self) { corner in
                rectangleRadius(corner.rawValue, key: .rectangleCorner(corner), value: radii[corner], corner: corner)
            }
        }
    }

    private func rectangleRadius(_ title: String, key: Field, value: Double, corner: RectangleCorner) -> some View {
        field(title, key: key, value: String(value)) { input in
            guard let radius = InspectorNumber.parse(input), CornerRadii.radiusRange.contains(radius), radius != value else { return }
            var edited = object
            edited.setRectangleRadius(radius, at: corner)
            publish(edited)
        }
    }

    private func polygonRadius(_ title: String, key: Field, value: Double, polygon: PolygonSettings) -> some View {
        field(title, key: key, value: String(value)) { input in
            guard let radius = InspectorNumber.parse(input), CornerRadii.radiusRange.contains(radius) else { return }
            var updated = polygon
            if case .polygonCorner(let index) = key {
                updated.setRadius(radius, at: index)
            } else {
                updated.cornerRadius = radius
            }
            var edited = object
            edited.polygon = updated
            publish(edited)
        }
    }

    private func field(_ title: String, key: Field, value: String, update: @escaping (String) -> Void) -> some View {
        InspectorFieldRow(title: title) {
            let isSides = key == .sides
            let limits: ClosedRange<Double> = isSides ? 3...64 : CornerRadii.radiusRange
            let radius = object.kind == .roundedRectangle ? min(object.width, object.height) / 8 : 0
            let defaultValue = isSides ? Double(PolygonSettings().sides) : radius
            InspectorNumericField(title: title, text: Binding(get: { drafts[key] ?? value }, set: {
                drafts[key] = $0
                update($0)
            }), focus: $focus, key: key, range: limits, defaultValue: defaultValue,
               fractionDigits: isSides ? 0 : 1, sensitivity: isSides ? 0.25 : 1) { scrubbing = $0 }
        }
    }

    private func publish(_ edited: CanvasObject) {
        if edited != object, edited.isValid { preview(edited) }
    }
}
