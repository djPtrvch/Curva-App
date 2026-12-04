import CoreGraphics
import Foundation
import QuartzCore
import UIKit

@MainActor
final class RasterSelectionOutline {
    private let container = CALayer()
    private let clip = CAShapeLayer()
    private let dark = CAShapeLayer()
    private let light = CAShapeLayer()
    private let smallDark = CAShapeLayer()
    private let smallLight = CAShapeLayer()
    private var region: RasterSelectionRegion?
    private var normalized: (moving: CGPath, small: CGPath?)?

    func install(on parent: CALayer) {
        parent.masksToBounds = true
        parent.addSublayer(container)
        container.mask = clip
        container.addSublayer(dark)
        container.addSublayer(light)
        dark.strokeColor = UIColor.black.cgColor
        dark.fillColor = nil
        dark.lineWidth = 2
        light.strokeColor = UIColor.white.cgColor
        light.fillColor = nil
        light.lineWidth = 1.5
        light.lineDashPattern = [4, 4]
        container.addSublayer(smallDark)
        container.addSublayer(smallLight)
        smallDark.strokeColor = UIColor.black.cgColor
        smallDark.fillColor = nil
        smallDark.lineWidth = 2
        smallLight.strokeColor = UIColor.white.cgColor
        smallLight.fillColor = nil
        smallLight.lineWidth = 0.9
        container.isHidden = true
    }

    func boundary(for region: RasterSelectionRegion?) -> (moving: CGPath, small: CGPath?)? {
        if region != self.region {
            self.region = region
            switch region {
            case .lasso(let lasso):
                normalized = (lasso.path(in: CGRect(x: 0, y: 0, width: 1, height: 1)), nil)
            case .wand(let wand):
                let contours = wand.closedContours()
                normalized = (contours.moving, contours.small)
            case nil: normalized = nil
            }
        }
        return normalized
    }

    func update(_ path: CGPath?, small: CGPath? = nil, crop: CGPath?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.isHidden = path == nil && small == nil
        clip.path = crop
        dark.path = path
        light.path = path
        smallDark.path = small
        smallLight.path = small
        if let parent = container.superlayer {
            container.frame = parent.bounds
            clip.frame = container.bounds
            dark.frame = container.bounds
            light.frame = container.bounds
            smallDark.frame = container.bounds
            smallLight.frame = container.bounds
        }
        CATransaction.commit()
        if path == nil || UIAccessibility.isReduceMotionEnabled {
            light.removeAnimation(forKey: "dash")
        } else if light.animation(forKey: "dash") == nil {
            let animation = CABasicAnimation(keyPath: "lineDashPhase")
            animation.fromValue = 0
            animation.toValue = 8
            animation.duration = 0.7
            animation.repeatCount = .infinity
            light.add(animation, forKey: "dash")
        }
    }
}
