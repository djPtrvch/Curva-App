import SwiftUI
import UIKit

struct PrecisionAdjustmentSlider: UIViewRepresentable {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double?
    let onEditing: (Bool) -> Void
    var precise = true
    var spokenValue: String? = nil
    var reset: (() -> Void)? = nil

    @Environment(\.isEnabled) private var isEnabled

    func makeUIView(context: Context) -> TrackView {
        TrackView(frame: .zero)
    }

    func updateUIView(_ track: TrackView, context: Context) {
        let span = range.upperBound - range.lowerBound
        track.isUserInteractionEnabled = isEnabled
        track.enabledAppearance = isEnabled
        track.precise = precise
        track.accessibilityTraits = isEnabled ? [.adjustable] : [.adjustable, .notEnabled]
        track.accessibilityLabel = title
        track.accessibilityValue = spokenValue ?? InspectorNumber.display(String(value))
        track.onEdit = onEditing
        track.onReset = reset
        track.onValue = { fraction in
            let raw = range.lowerBound + fraction * span
            let rounded: Double
            if let step { rounded = (raw / step).rounded() * step }
            else { rounded = raw }
            let clamped = min(range.upperBound, max(range.lowerBound, rounded))
            value = clamped
            return (clamped - range.lowerBound) / span
        }
        track.displayValue = (value - range.lowerBound) / span
    }

    static func movementGain(verticalOffset: CGFloat) -> CGFloat {
        let distance = max(0, abs(verticalOffset) - 10)
        return 1 / (1 + distance / 16)
    }

    @MainActor
    final class TrackView: UIView, UIGestureRecognizerDelegate {
        var displayValue: Double = 0 { didSet { setNeedsDisplay() } }
        var enabledAppearance = true { didSet { setNeedsDisplay() } }
        var precise = true {
            didSet {
                singleTap?.isEnabled = !precise
                accessibilityHint = precise ? "Move vertically while dragging for finer adjustment." : nil
            }
        }
        var onEdit: ((Bool) -> Void)?
        var onReset: (() -> Void)? {
            didSet {
                resetTap?.isEnabled = onReset != nil
                accessibilityCustomActions = onReset == nil ? nil : [
                    UIAccessibilityCustomAction(name: "Reset to Default", target: self,
                                                selector: #selector(resetForAccessibility))
                ]
            }
        }
        var onValue: ((Double) -> Double)?
        private var resetTap: UITapGestureRecognizer?
        private var singleTap: UITapGestureRecognizer?
        private(set) var isAdjusting = false

        private var previousX: CGFloat = 0
        private var startValue: Double = 0
        private var fraction: Double = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            isOpaque = false
            backgroundColor = .clear
            contentMode = .redraw
            isAccessibilityElement = true
            let drag = UIPanGestureRecognizer(target: self, action: #selector(adjust(_:)))
            drag.maximumNumberOfTouches = 1
            drag.delegate = self
            addGestureRecognizer(drag)

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(resetValue))
            doubleTap.numberOfTapsRequired = 2
            resetTap = doubleTap
            addGestureRecognizer(doubleTap)

            let tap = UITapGestureRecognizer(target: self, action: #selector(jumpToValue(_:)))
            tap.require(toFail: doubleTap)
            singleTap = tap
            tap.isEnabled = false
            addGestureRecognizer(tap)
        }

        required init?(coder: NSCoder) { return nil }

        private var travel: CGFloat { max(1, bounds.width - 18) }
        private var direction: CGFloat {
            effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
        }
        private var startX: CGFloat { direction > 0 ? 9 : 9 + travel }
        private var thumbX: CGFloat { startX + direction * travel * CGFloat(displayValue) }

        override func draw(_ rect: CGRect) {
            let y = bounds.midY
            let alpha: CGFloat = enabledAppearance ? 1 : 0.45
            UIColor(white: 0.34, alpha: alpha).setFill()
            UIBezierPath(roundedRect: CGRect(x: 9, y: y - 2, width: travel, height: 4),
                         cornerRadius: 2).fill()
            UIColor(white: 0.59, alpha: alpha).setFill()
            UIBezierPath(roundedRect: CGRect(x: min(startX, thumbX), y: y - 2,
                                            width: abs(thumbX - startX), height: 4),
                         cornerRadius: 2).fill()
            UIColor(white: 1, alpha: alpha).setFill()
            UIBezierPath(ovalIn: CGRect(x: thumbX - 8, y: y - 8, width: 16, height: 16)).fill()
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isUserInteractionEnabled else { return false }
            guard let drag = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let shift = drag.translation(in: self)
            if abs(shift.x) + abs(shift.y) > 0 {
                return abs(shift.x) > abs(shift.y)
            }
            let velocity = drag.velocity(in: self)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer is UIPanGestureRecognizer,
                  let scrollView = otherGestureRecognizer.view as? UIScrollView else { return false }
            return isDescendant(of: scrollView) && otherGestureRecognizer === scrollView.panGestureRecognizer
        }

        @objc private func adjust(_ drag: UIPanGestureRecognizer) {
            let point = drag.location(in: self)
            switch drag.state {
            case .began:
                previousX = point.x - drag.translation(in: self).x
                startValue = displayValue
                fraction = startValue
                isAdjusting = true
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
            let gain: CGFloat = precise ? PrecisionAdjustmentSlider.movementGain(verticalOffset: point.y - bounds.midY) : 1
            let delta = (point.x - previousX) * direction * gain / travel
            previousX = point.x
            fraction = min(1, max(0, fraction + Double(delta)))
            apply(fraction)
        }

        private func finishAdjustment() {
            isAdjusting = false
            onEdit?(false)
        }

        override func accessibilityIncrement() {
            if isUserInteractionEnabled { apply(min(1, displayValue + 0.01)) }
        }

        override func accessibilityDecrement() {
            if isUserInteractionEnabled { apply(max(0, displayValue - 0.01)) }
        }

        private func apply(_ fraction: Double) {
            if let updated = onValue?(fraction) {
                displayValue = updated
            }
        }

        @objc private func jumpToValue(_ tap: UITapGestureRecognizer) {
            let x = tap.location(in: self).x
            let position = Double((x - startX) * direction / travel)
            apply(min(1, max(0, position)))
        }

        @objc private func resetValue() {
            if isUserInteractionEnabled && !isAdjusting { onReset?() }
        }

        @objc private func resetForAccessibility() -> Bool {
            guard isUserInteractionEnabled, !isAdjusting, let onReset else { return false }
            onReset()
            return true
        }
    }
}
