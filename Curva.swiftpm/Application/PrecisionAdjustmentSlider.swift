import SwiftUI
import UIKit

struct PrecisionAdjustmentSlider: UIViewRepresentable {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let onEditing: (Bool) -> Void
    let reset: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    func makeUIView(context: Context) -> TrackView {
        TrackView(frame: .zero)
    }

    func updateUIView(_ track: TrackView, context: Context) {
        let span = range.upperBound - range.lowerBound
        track.isUserInteractionEnabled = isEnabled
        track.slider.isEnabled = isEnabled
        track.accessibilityTraits = isEnabled ? [.adjustable] : [.adjustable, .notEnabled]
        track.accessibilityLabel = title
        track.accessibilityValue = InspectorNumber.display(String(value))
        track.onEdit = onEditing
        track.onReset = reset
        track.onValue = { fraction in
            let raw = range.lowerBound + fraction * span
            let rounded = (raw / step).rounded() * step
            let clamped = min(range.upperBound, max(range.lowerBound, rounded))
            if abs(clamped - value) > 0.000_000_01 { value = clamped }
            return Float((clamped - range.lowerBound) / span)
        }
        if !track.isAdjusting {
            track.slider.setValue(Float((value - range.lowerBound) / span), animated: false)
        }
    }

    static func movementGain(verticalOffset: CGFloat) -> CGFloat {
        let distance = max(0, abs(verticalOffset) - 10)
        return 1 / (1 + distance / 16)
    }

    @MainActor
    final class TrackView: UIView, UIGestureRecognizerDelegate {
        let slider = UISlider(frame: .zero)
        var onEdit: ((Bool) -> Void)?
        var onReset: (() -> Void)?
        var onValue: ((Double) -> Float)?
        private(set) var isAdjusting = false

        private var previousX: CGFloat = 0
        private var startValue: Double = 0
        private var fraction: Double = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            slider.isUserInteractionEnabled = false
            slider.isAccessibilityElement = false
            slider.accessibilityElementsHidden = true
            slider.minimumTrackTintColor = UIColor(white: 0.59, alpha: 1)
            addSubview(slider)

            isAccessibilityElement = true
            accessibilityHint = "Move vertically while dragging for finer adjustment."
            accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "Reset to Default", target: self,
                                            selector: #selector(resetForAccessibility))
            ]

            let drag = UIPanGestureRecognizer(target: self, action: #selector(adjust(_:)))
            drag.maximumNumberOfTouches = 1
            drag.delegate = self
            addGestureRecognizer(drag)

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(resetValue))
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
        }

        required init?(coder: NSCoder) { return nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            slider.frame = bounds
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isUserInteractionEnabled else { return false }
            guard let drag = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let point = drag.location(in: slider)
            let shift = drag.translation(in: slider)
            let start = CGPoint(x: point.x - shift.x, y: point.y - shift.y)
            let track = slider.trackRect(forBounds: slider.bounds)
            let thumb = slider.thumbRect(forBounds: slider.bounds, trackRect: track, value: slider.value)
            return thumb.insetBy(dx: -6, dy: -6).contains(start) || abs(shift.x) > abs(shift.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer is UIPanGestureRecognizer,
                  let scrollView = otherGestureRecognizer.view as? UIScrollView else { return false }
            return isDescendant(of: scrollView) && otherGestureRecognizer === scrollView.panGestureRecognizer
        }

        @objc private func adjust(_ drag: UIPanGestureRecognizer) {
            let point = drag.location(in: slider)
            switch drag.state {
            case .began:
                previousX = point.x - drag.translation(in: slider).x
                startValue = Double(slider.value)
                fraction = startValue
                isAdjusting = true
                slider.isHighlighted = true
                onEdit?(true)
                updateDrag(at: point)
            case .changed:
                updateDrag(at: point)
            case .ended:
                updateDrag(at: point)
                finishAdjustment()
            case .cancelled, .failed:
                if isAdjusting {
                    apply(startValue)
                    finishAdjustment()
                }
            default:
                break
            }
        }

        private func updateDrag(at point: CGPoint) {
            guard isAdjusting else { return }
            let bounds = slider.bounds
            let track = slider.trackRect(forBounds: bounds)
            let minimum = slider.thumbRect(forBounds: bounds, trackRect: track, value: 0).midX
            let maximum = slider.thumbRect(forBounds: bounds, trackRect: track, value: 1).midX
            let travel = max(1, abs(maximum - minimum))
            let direction: CGFloat = maximum >= minimum ? 1 : -1
            let gain = PrecisionAdjustmentSlider.movementGain(verticalOffset: point.y - track.midY)
            let delta = (point.x - previousX) * direction * gain / travel
            previousX = point.x
            fraction = min(1, max(0, fraction + Double(delta)))
            apply(fraction)
        }

        private func finishAdjustment() {
            isAdjusting = false
            slider.isHighlighted = false
            onEdit?(false)
        }

        override func accessibilityIncrement() {
            if isUserInteractionEnabled { apply(min(1, Double(slider.value) + 0.01)) }
        }

        override func accessibilityDecrement() {
            if isUserInteractionEnabled { apply(max(0, Double(slider.value) - 0.01)) }
        }

        private func apply(_ fraction: Double) {
            if let updated = onValue?(fraction) {
                slider.setValue(updated, animated: false)
            }
        }

        @objc private func resetValue() {
            if isUserInteractionEnabled && !isAdjusting { onReset?() }
        }

        @objc private func resetForAccessibility() -> Bool {
            guard isUserInteractionEnabled, !isAdjusting else { return false }
            onReset?()
            return true
        }
    }
}
