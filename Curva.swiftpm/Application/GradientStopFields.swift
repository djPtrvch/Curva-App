import Foundation
import SwiftUI

struct GradientStopFields: View {
    @Binding var gradient: ShapeGradient
    let interaction: (InspectorInteraction, Bool) -> Void
    @State private var selectedID: UUID?

    private var stops: [GradientStop] { gradient.resolvedStops }

    private var activeID: UUID? {
        stops.first { $0.id == selectedID }?.id ?? stops.first?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Color Stop") {
                Picker("Color Stop", selection: Binding(get: { activeID }, set: { selectedID = $0 })) {
                    ForEach(stops) { stop in
                        Text(stopTitle(stop)).tag(Optional(stop.id))
                    }
                }
                .labelsHidden()
            }

            if let stop = stops.first(where: { $0.id == activeID }) {
                stopFields(stop)
                    .id(stop.id)
            }

            Button {
                if let id = gradient.addStop() { selectedID = id }
            } label: {
                Label("Add Color", systemImage: "plus.circle")
            }
            .buttonStyle(InspectorButtonStyle())
        }
        .onDisappear {
            interaction(.gradientStop, false)
            interaction(.gradientStopColor, false)
        }
    }

    private func stopFields(_ stop: GradientStop) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            InspectorColorField(title: "Stop Color", value: colorBinding(for: stop),
                                onEditing: { interaction(.gradientStopColor, $0) })
            InspectorSliderField(title: "Stop Opacity", value: opacityBinding(for: stop),
                                 range: 0...1, defaultValue: 1, step: 0.01, percent: true) { interaction(.gradientStop, $0) }

            if stop.position > 0 && stop.position < 1 {
                InspectorSliderField(title: "Position", value: positionBinding(for: stop),
                                     range: 0...1, defaultValue: defaultPosition(of: stop), percent: true) { interaction(.gradientStop, $0) }
                Button(role: .destructive) {
                    gradient.removeStop(stop.id)
                    selectedID = nil
                } label: {
                    Label("Remove Color", systemImage: "minus.circle")
                }
                .buttonStyle(InspectorButtonStyle())
            }
        }
        .onDisappear { interaction(.gradientStop, false) }
    }

    private func defaultPosition(of stop: GradientStop) -> Double {
        guard let index = stops.firstIndex(where: { $0.id == stop.id }),
              index > 0, index + 1 < stops.count else { return stop.position }
        return (stops[index - 1].position + stops[index + 1].position) / 2
    }

    private func colorBinding(for stop: GradientStop) -> Binding<RGBA> {
        Binding(get: { stops.first { $0.id == stop.id }?.color ?? stop.color },
                set: { gradient.setColor($0, for: stop.id) })
    }

    private func opacityBinding(for stop: GradientStop) -> Binding<Double> {
        let color = colorBinding(for: stop)
        return Binding(get: { color.wrappedValue.alpha }, set: { alpha in
            let current = color.wrappedValue
            color.wrappedValue = RGBA(red: current.red, green: current.green, blue: current.blue, alpha: alpha)
        })
    }

    private func positionBinding(for stop: GradientStop) -> Binding<Double> {
        Binding(get: { stops.first { $0.id == stop.id }?.position ?? stop.position },
                set: { gradient.setPosition($0, for: stop.id) })
    }

    private func stopTitle(_ stop: GradientStop) -> String {
        let index = stops.firstIndex(where: { $0.id == stop.id }) ?? 0
        return "Color \(index + 1) · \(percent(stop.position))"
    }

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}
