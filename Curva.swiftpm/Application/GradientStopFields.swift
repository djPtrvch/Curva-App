import CoreGraphics
import Foundation
import SwiftUI

struct GradientStopFields: View {
    @Binding var gradient: ShapeGradient
    let interaction: (InspectorInteraction, Bool) -> Void
    @State private var selectedID: UUID?

    private var activeStop: GradientStop? {
        let stops = gradient.resolvedStops
        return stops.first { $0.id == selectedID } ?? stops.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GradientStopStrip(
                gradient: $gradient,
                selection: Binding(get: { activeStop?.id }, set: { selectedID = $0 }),
                onDragging: { interaction(.gradientStop, $0) }
            )
            if let stop = activeStop {
                InspectorColorField(title: "Color", value: colorBinding(for: stop),
                                    onEditing: { interaction(.gradientStopColor, $0) })
                    .id(stop.id)
            }
        }
    }

    private func colorBinding(for stop: GradientStop) -> Binding<RGBA> {
        Binding(get: { gradient.resolvedStops.first { $0.id == stop.id }?.color ?? stop.color },
                set: { gradient.setColor($0, for: stop.id) })
    }
}

private struct GradientStopStrip: View {
    @Binding var gradient: ShapeGradient
    @Binding var selection: UUID?
    let onDragging: (Bool) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @GestureState private var gestureActive = false
    @State private var draggedStop: GradientStop?

    private let inset: CGFloat = 14
    private let markerY: CGFloat = 33
    private let coordinateSpace = "gradientStopStrip"

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 2 * inset)
            ZStack(alignment: .topLeading) {
                track
                    .frame(width: width, height: 28)
                    .padding(.leading, inset)
                ForEach(gradient.resolvedStops) { stop in
                    marker(stop)
                        .frame(width: 28, height: 36)
                        .contentShape(Rectangle())
                        .highPriorityGesture(stopDrag(for: stop, trackWidth: width))
                        .position(x: inset + CGFloat(stop.position) * width, y: markerY)
                        .zIndex(selection == stop.id ? 1 : 0)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .coordinateSpace(name: coordinateSpace)
            .simultaneousGesture(stopTaps(trackWidth: width))
        }
        .frame(height: 52)
        .onChange(of: gestureActive) { _, active in
            if !active { finishDrag() }
        }
        .onDisappear { finishDrag() }
        .accessibilityRepresentation {
            Picker("Gradient color stop", selection: $selection) {
                ForEach(gradient.resolvedStops) { stop in
                    let percent = Int((stop.position * 100).rounded())
                    Text("Color at \(percent)%").tag(Optional(stop.id))
                }
            }
            .accessibilityAction(named: Text("Add Color")) {
                if let id = gradient.addStop() { selection = id }
            }
            .accessibilityAction(named: Text("Remove Color")) {
                if let selection { gradient.removeStop(selection) }
            }
            .accessibilityAction(named: Text("Move Left")) { nudgeStop(by: -0.02) }
            .accessibilityAction(named: Text("Move Right")) { nudgeStop(by: 0.02) }
        }
    }

    private func stopTaps(trackWidth: CGFloat) -> some Gesture {
        SpatialTapGesture(count: 2)
            .exclusively(before: SpatialTapGesture())
            .onEnded { result in
                guard isEnabled else { return }
                switch result {
                case .first(let tap):
                    editStop(at: tap.location, trackWidth: trackWidth)
                case .second(let tap):
                    selectStop(at: tap.location.x, trackWidth: trackWidth)
                }
            }
    }

    private func stopDrag(for stop: GradientStop, trackWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(coordinateSpace))
            .updating($gestureActive) { _, active, _ in active = true }
            .onChanged { gesture in
                guard isEnabled else { return }
                if draggedStop == nil {
                    guard abs(gesture.translation.width) >= abs(gesture.translation.height) else { return }
                    draggedStop = stop
                    selection = stop.id
                    onDragging(true)
                }
                guard let draggedStop else { return }
                let position = draggedStop.position + Double(gesture.translation.width / trackWidth)
                gradient.setPosition(position, for: draggedStop.id)
            }
            .onEnded { _ in finishDrag() }
    }

    private func finishDrag() {
        guard draggedStop != nil else { return }
        draggedStop = nil
        onDragging(false)
    }

    private func editStop(at point: CGPoint, trackWidth: CGFloat) {
        if let stop = nearestStop(at: point.x, trackWidth: trackWidth) {
            let markerX = inset + CGFloat(stop.position) * trackWidth
            if hypot(point.x - markerX, point.y - markerY) <= 12 {
                if gradient.resolvedStops.count > 2 {
                    gradient.removeStop(stop.id)
                    if selection == stop.id { selection = nearestStop(at: point.x, trackWidth: trackWidth)?.id }
                } else {
                    selection = stop.id
                }
                return
            }
        }
        let position = Double(min(1, max(0, (point.x - inset) / trackWidth)))
        if let id = gradient.addStop(at: position) { selection = id }
    }

    private func nudgeStop(by delta: Double) {
        guard let stop = gradient.resolvedStops.first(where: { $0.id == selection }) else { return }
        gradient.setPosition(stop.position + delta, for: stop.id)
    }

    private var track: some View {
        let stops = gradient.renderedStops.map {
            Gradient.Stop(color: Color(cgColor: $0.color.cgColor), location: CGFloat($0.position))
        }
        return checkerboard
            .overlay {
                LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var checkerboard: some View {
        Canvas { context, size in
            let tile: CGFloat = 7
            let columns = Int(ceil(size.width / tile))
            let rows = Int(ceil(size.height / tile))
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(Color(white: 0.66)))
            var squares = Path()
            for row in 0..<rows {
                for column in 0..<columns where (row + column).isMultiple(of: 2) {
                    let x = CGFloat(column) * tile
                    let y = CGFloat(row) * tile
                    squares.addRect(CGRect(x: x, y: y, width: tile, height: tile))
                }
            }
            context.fill(squares, with: .color(Color(white: 0.48)))
        }
    }

    private func marker(_ stop: GradientStop) -> some View {
        let swatch = Color(red: stop.color.red, green: stop.color.green, blue: stop.color.blue)
        return Circle()
            .fill(swatch)
            .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
            .padding(3)
            .background {
                Circle().fill(selection == stop.id ? Color(uiColor: CurvaTheme.orange) : .clear)
            }
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            .frame(width: 24, height: 24)
    }

    private func nearestStop(at x: CGFloat, trackWidth: CGFloat) -> GradientStop? {
        let position = (x - inset) / trackWidth
        return gradient.resolvedStops.min {
            abs(CGFloat($0.position) - position) < abs(CGFloat($1.position) - position)
        }
    }

    private func selectStop(at x: CGFloat, trackWidth: CGFloat) {
        guard let nearest = nearestStop(at: x, trackWidth: trackWidth) else { return }
        let position = (x - inset) / trackWidth
        let limit = abs(CGFloat(nearest.position) - position) + 7 / trackWidth
        let nearby = gradient.resolvedStops.filter { abs(CGFloat($0.position) - position) <= limit }
        if nearby.count > 1, let index = nearby.firstIndex(where: { $0.id == selection }) {
            selection = nearby[(index + 1) % nearby.count].id
        } else {
            selection = nearest.id
        }
    }
}
