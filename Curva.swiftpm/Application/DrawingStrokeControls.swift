import Foundation
import SwiftUI

struct DrawingStrokeControls: View {
    @Binding var stroke: ShapeStroke
    @Binding var adjusting: Bool

    var body: some View {
        HStack(spacing: 6) {
            StrokeWidthSlider(width: $stroke.width, adjusting: $adjusting, title: "Stroke Width")
            RGBAColorPicker(title: "Stroke Color", value: Binding(
                get: { stroke.customColor ?? stroke.color.rgba },
                set: { stroke.customColor = $0 }
            ))
            .labelsHidden()
            .frame(width: 44, height: 44)
        }
    }
}

struct StrokeWidthSlider: View {
    @Binding var width: Double
    @Binding var adjusting: Bool
    let title: String

    private var position: Binding<Double> {
        Binding(get: { sqrt(width) }, set: {
            width = min(ShapeStroke.maximumDrawingWidth, ($0 * $0).rounded())
        })
    }

    var body: some View {
        HStack(spacing: 6) {
            lineMark(2)
            PrecisionAdjustmentSlider(
                title: title, value: position, range: 1...sqrt(ShapeStroke.maximumDrawingWidth),
                step: nil, onEditing: { adjusting = $0 }, precise: false,
                spokenValue: "\(Int(width)) pixels"
            )
            .frame(width: 172, height: 44)
            lineMark(6)
            Text("\(Int(width).formatted()) px")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(minWidth: 62, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .onDisappear { adjusting = false }
    }

    private func lineMark(_ thickness: CGFloat) -> some View {
        Capsule()
            .fill(.primary)
            .frame(width: 18, height: thickness)
            .accessibilityHidden(true)
    }
}
