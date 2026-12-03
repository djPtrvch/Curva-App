import UIKit
import UIKit.UIGestureRecognizerSubclass

final class ResizeGesture: UIGestureRecognizer {
    var startsOnHandle: ((CGPoint) -> Bool)?
    private(set) var start = CGPoint.zero
    private(set) var translation = CGPoint.zero
    private(set) var constrainSize = false
    var hasHandle: Bool { handleTouch != nil }

    private var handleTouch: UITouch?
    private var modifierTouch: UITouch?
    private var modifierStart = CGPoint.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view else { return }
        for touch in touches {
            let position = touch.location(in: view)
            if handleTouch == nil, startsOnHandle?(position) == true {
                handleTouch = touch
                start = position
            } else if modifierTouch == nil {
                modifierTouch = touch
                modifierStart = position
            }
        }
        if state == .began || state == .changed {
            refreshModifier()
            state = .changed
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view else { return }
        guard let handleTouch else {
            if let modifierTouch, movedModifier(modifierTouch, in: view) { state = .failed }
            return
        }
        let location = handleTouch.location(in: view)
        translation = CGPoint(x: location.x - start.x, y: location.y - start.y)
        refreshModifier()
        if state == .possible {
            if modifierTouch != nil, !constrainSize {
                state = .failed
            } else if hypot(translation.x, translation.y) >= 5 {
                state = .began
            }
        } else {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let handleTouch, touches.contains(handleTouch), let view {
            let location = handleTouch.location(in: view)
            translation = CGPoint(x: location.x - start.x, y: location.y - start.y)
            refreshModifier()
            state = state == .possible ? .failed : .ended
        } else if let modifierTouch, touches.contains(modifierTouch) {
            self.modifierTouch = nil
            constrainSize = false
            if state == .began || state == .changed {
                state = .changed
            } else if handleTouch == nil {
                state = .failed
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        handleTouch = nil
        modifierTouch = nil
        translation = .zero
        constrainSize = false
    }

    private func refreshModifier() {
        guard let view, let modifierTouch else {
            constrainSize = false
            return
        }
        constrainSize = !movedModifier(modifierTouch, in: view)
    }

    private func movedModifier(_ touch: UITouch, in view: UIView) -> Bool {
        let position = touch.location(in: view)
        return hypot(position.x - modifierStart.x, position.y - modifierStart.y) > 10
    }
}
