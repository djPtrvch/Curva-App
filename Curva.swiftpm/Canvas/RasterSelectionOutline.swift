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
    private var region: RasterSelectionRegion?
    private var normalized: CGPath?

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
        container.isHidden = true
    }

    func boundary(for region: RasterSelectionRegion?) -> CGPath? {
        if region != self.region {
            self.region = region
            switch region {
            case .lasso(let lasso): normalized = lasso.path(in: CGRect(x: 0, y: 0, width: 1, height: 1))
            case .wand(let wand): normalized = wand.boundary()
            case nil: normalized = nil
            }
        }
        return normalized
    }

    func update(_ path: CGPath?, crop: CGPath?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.isHidden = path == nil
        clip.path = crop
        dark.path = path
        light.path = path
        if let parent = container.superlayer {
            container.frame = parent.bounds
            clip.frame = container.bounds
            dark.frame = container.bounds
            light.frame = container.bounds
        }
        CATransaction.commit()
    }
}
