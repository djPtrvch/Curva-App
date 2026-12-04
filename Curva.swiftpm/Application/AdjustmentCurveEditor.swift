import SwiftUI
import UIKit

private typealias CurvePoint = ImageAdjustments.CurvePoint

struct AdjustmentCurveEditor: View {
    let channel: ImageAdjustments.CurveChannel
    let name: String
    let color: Color
    @Binding var points: [ImageAdjustments.CurvePoint]
    let onEditing: (Bool) -> Void

    var body: some View {
        Canvas { context, size in
            let graph = CurveGraphCoordinates(size: size)
            var grid = Path()
            for index in 0...4 {
                let fraction = Double(index) / 4.0
                grid.move(to: graph.location(x: fraction, y: 0))
                grid.addLine(to: graph.location(x: fraction, y: 1))
                grid.move(to: graph.location(x: 0, y: fraction))
                grid.addLine(to: graph.location(x: 1, y: fraction))
            }
            context.stroke(grid, with: .color(Color.primary.opacity(0.15)), lineWidth: 1)

            let curve = AdjustmentCurve(points: points.filter { $0.followsCurve != true })
            var path = Path()
            path.move(to: graph.location(x: 0, y: points[0].y))
            for sample in 1...128 {
                let x = Double(sample) / 128.0
                path.addLine(to: graph.location(x: x, y: curve.value(at: x)))
            }
            context.stroke(path, with: .color(color), lineWidth: 2)
            for point in points {
                let displayY = point.followsCurve == true ? curve.value(at: point.x) : point.y
                let center = graph.location(x: point.x, y: displayY)
                let dot = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: dot), with: .color(color))
            }
        }
        .overlay {
            CurveTouchSurface(channel: channel, points: $points, onEditing: onEditing)
                .accessibilityHidden(true)
        }
        .transaction { $0.animation = nil }
        .frame(height: 150)
        .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("\(name) curve")
        .accessibilityHint("Drag a point. Double-tap an empty position to add a point or an interior point to remove it.")
        .onDisappear { onEditing(false) }
    }
}

private struct CurveGraphCoordinates {
    let size: CGSize
    private let inset: CGFloat = 12

    private var width: CGFloat { max(1, size.width - 2 * inset) }
    private var height: CGFloat { max(1, size.height - 2 * inset) }

    func location(x: Double, y: Double) -> CGPoint {
        CGPoint(x: inset + CGFloat(x) * width, y: inset + CGFloat(1 - y) * height)
    }

    func point(at location: CGPoint) -> CurvePoint {
        let x = Double((location.x - inset) / width)
        let y = 1 - Double((location.y - inset) / height)
        return CurvePoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }

    func hit(_ location: CGPoint, points: [CurvePoint]) -> Int? {
        var nearest: Int?
        var best: CGFloat = 18
        let curve = AdjustmentCurve(points: points.filter { $0.followsCurve != true })
        for (index, point) in points.enumerated() {
            let y = point.followsCurve == true ? curve.value(at: point.x) : point.y
            let center = self.location(x: point.x, y: y)
            let distance = hypot(location.x - center.x, location.y - center.y)
            if distance < best {
                best = distance
                nearest = index
            }
        }
        return nearest
    }
}

private struct CurveTouchSurface: UIViewRepresentable {
    let channel: ImageAdjustments.CurveChannel
    @Binding var points: [CurvePoint]
    let onEditing: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeUIView(context: Context) -> TouchView { TouchView(frame: .zero) }

    func updateUIView(_ view: TouchView, context: Context) {
        view.configure(channel: channel, points: points)
        view.isUserInteractionEnabled = isEnabled
        view.onChange = { points = $0 }
        view.onEditing = onEditing
    }

    final class TouchView: UIView, UIGestureRecognizerDelegate {
        private var points: [CurvePoint] = CurvePoint.identity
        private var channel: ImageAdjustments.CurveChannel?
        private var candidate: (index: Int, location: CGPoint)?
        var onChange: (([CurvePoint]) -> Void)?
        var onEditing: ((Bool) -> Void)?
        private var start: (index: Int, points: [CurvePoint], center: CGPoint)?
        private var graph: CurveGraphCoordinates { CurveGraphCoordinates(size: bounds.size) }

        override init(frame: CGRect) {
            super.init(frame: frame)
            let drag = UIPanGestureRecognizer(target: self, action: #selector(dragPoint(_:)))
            drag.maximumNumberOfTouches = 1
            drag.delegate = self
            addGestureRecognizer(drag)

            let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
            tap.numberOfTapsRequired = 2
            addGestureRecognizer(tap)
        }

        required init?(coder: NSCoder) { return nil }

        func configure(channel: ImageAdjustments.CurveChannel, points: [CurvePoint]) {
            if self.channel != channel {
                candidate = nil
                self.channel = channel
                self.points = points
            }
            if start == nil { self.points = points }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let location = touch.location(in: self)
            guard let index = graph.hit(location, points: points) else {
                candidate = nil
                return false
            }
            candidate = (index, location)
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer is UIPanGestureRecognizer,
                  let scrollView = otherGestureRecognizer.view as? UIScrollView else { return false }
            return isDescendant(of: scrollView) && otherGestureRecognizer === scrollView.panGestureRecognizer
        }

        @objc private func dragPoint(_ drag: UIPanGestureRecognizer) {
            switch drag.state {
            case .began:
                guard let candidate, points.indices.contains(candidate.index) else { return }
                let original = points[candidate.index]
                let curve = AdjustmentCurve(points: points.filter { $0.followsCurve != true })
                let y = original.followsCurve == true ? curve.value(at: original.x) : original.y
                let center = graph.location(x: original.x, y: y)
                start = (candidate.index, points, center)
                onEditing?(true)
                movePoint(to: drag.location(in: self), from: candidate.location)
            case .changed:
                if let candidate { movePoint(to: drag.location(in: self), from: candidate.location) }
            case .ended:
                if let candidate { movePoint(to: drag.location(in: self), from: candidate.location) }
                finishDrag()
            case .cancelled, .failed:
                if let start, candidate != nil { publish(start.points) }
                finishDrag()
            default:
                break
            }
        }

        private func movePoint(to location: CGPoint, from origin: CGPoint) {
            guard let start else { return }
            var updated = start.points
            let index = start.index
            let original = updated[index]
            let center = start.center
            let xOffset = location.x - origin.x
            let yOffset = location.y - origin.y
            var moved = graph.point(at: CGPoint(x: center.x + xOffset, y: center.y + yOffset))
            if index == 0 || index == updated.count - 1 {
                moved.x = original.x
            } else {
                let lower = updated[index - 1].x + CurvePoint.minimumSpacing
                let upper = updated[index + 1].x - CurvePoint.minimumSpacing
                moved.x = min(upper, max(lower, moved.x))
            }
            updated[index] = moved
            publish(updated)
        }

        private func publish(_ updated: [CurvePoint]) {
            guard updated != points else { return }
            points = updated
            onChange?(updated)
        }

        private func finishDrag() {
            guard start != nil else { return }
            start = nil
            candidate = nil
            onEditing?(false)
        }

        @objc private func doubleTap(_ tap: UITapGestureRecognizer) {
            guard start == nil else { return }
            let location = tap.location(in: self)
            var updated = points
            if let index = graph.hit(location, points: points) {
                guard index > 0, index < points.count - 1 else { return }
                updated.remove(at: index)
            } else {
                guard points.count < CurvePoint.maximumCount else { return }
                var point = graph.point(at: location)
                let curve = AdjustmentCurve(points: points.filter { $0.followsCurve != true })
                point.y = curve.value(at: point.x)
                point.followsCurve = true
                guard let index = points.firstIndex(where: { $0.x > point.x }), index > 0,
                      point.x - points[index - 1].x >= CurvePoint.minimumSpacing,
                      points[index].x - point.x >= CurvePoint.minimumSpacing else { return }
                updated.insert(point, at: index)
            }
            publish(updated)
        }
    }
}
