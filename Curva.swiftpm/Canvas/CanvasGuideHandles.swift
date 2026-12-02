import Foundation
import UIKit

@MainActor
struct CanvasGuideHandles {
    enum Tap {
        case add(GuideAxis)
        case remove(UUID)
    }

    let aids: ArtboardAids
    let viewport: CanvasViewport
    let bounds: CGRect
    let pageSize: CGSize

    private var visiblePage: CGRect {
        viewport.viewRect(for: CGRect(origin: .zero, size: pageSize)).intersection(bounds)
    }

    private var shownGuides: [ArtboardGuide] { aids.showGuides ? aids.guides : [] }

    func target(at point: CGPoint) -> Tap? {
        let page = visiblePage
        guard !page.isNull, !page.isEmpty else { return nil }
        if let guide = marker(at: point) { return .remove(guide.id) }
        let top = abs(point.y - page.minY)
        let left = abs(point.x - page.minX)
        let onTop = top <= 12 && (page.minX...page.maxX).contains(point.x)
        let onLeft = left <= 12 && (page.minY...page.maxY).contains(point.y)
        if onTop && (!onLeft || top <= left) { return .add(.vertical) }
        if onLeft { return .add(.horizontal) }
        guard page.contains(point) else { return nil }
        var closest: ArtboardGuide?
        var best: CGFloat = 8
        for guide in shownGuides {
            let position = screenCoordinate(of: guide)
            let distance = abs(position - (guide.axis == .vertical ? point.x : point.y))
            if distance < best {
                best = distance
                closest = guide
            }
        }
        return closest.map { .remove($0.id) }
    }

    func marker(at point: CGPoint) -> ArtboardGuide? {
        let page = visiblePage
        guard !page.isNull, !page.isEmpty else { return nil }
        var closest: ArtboardGuide?
        var best: CGFloat = 19
        for guide in shownGuides {
            guard let marker = markerLayout(of: guide, in: page) else { continue }
            let distance = hypot(point.x - marker.center.x, point.y - marker.center.y)
            if distance < best {
                best = distance
                closest = guide
            }
        }
        return closest
    }

    func coordinate(at point: CGPoint, axis: GuideAxis) -> Double {
        let documentPoint = viewport.documentPoint(at: point)
        return snapped(axis == .vertical ? documentPoint.x : documentPoint.y, axis: axis)
    }

    func moved(_ guide: ArtboardGuide, by translation: CGPoint) -> ArtboardGuide {
        let delta = guide.axis == .vertical ? translation.x : translation.y
        var updated = guide
        if delta != 0 {
            let position = CGFloat(guide.position) + delta / viewport.scale
            updated.position = snapped(position, axis: guide.axis)
        }
        return updated
    }

    func draw(in context: CGContext) {
        let page = visiblePage
        guard !page.isNull, !page.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(UIColor(white: 0.41, alpha: 0.95).cgColor)
        context.setStrokeColor(UIColor(white: 0.68, alpha: 0.88).cgColor)
        context.setLineWidth(1)
        context.setLineJoin(.round)
        for guide in shownGuides {
            guard let marker = markerLayout(of: guide, in: page) else { continue }
            let shoulder = marker.depth * 0.48
            let halfWidth: CGFloat = 10
            let profile: [(depth: CGFloat, lateral: CGFloat)] = [
                (marker.depth, -halfWidth), (shoulder, -halfWidth), (0, 0),
                (shoulder, halfWidth), (marker.depth, halfWidth)
            ]
            let points = profile.map { point in
                let depth = point.depth * marker.direction
                if guide.axis == .vertical {
                    return CGPoint(x: marker.tip.x + point.lateral, y: marker.tip.y + depth)
                }
                return CGPoint(x: marker.tip.x + depth, y: marker.tip.y + point.lateral)
            }
            context.addLines(between: points)
            context.closePath()
            context.drawPath(using: .fillStroke)
        }
    }

    private func screenCoordinate(of guide: ArtboardGuide) -> CGFloat {
        let coordinate = CGFloat(guide.position)
        let screen = viewport.viewPoint(at: CGPoint(x: coordinate, y: coordinate))
        return guide.axis == .vertical ? screen.x : screen.y
    }

    private struct MarkerLayout {
        let tip: CGPoint
        let center: CGPoint
        let depth: CGFloat
        let direction: CGFloat
    }

    private func markerLayout(of guide: ArtboardGuide, in page: CGRect) -> MarkerLayout? {
        let position = screenCoordinate(of: guide)
        let vertical = guide.axis == .vertical
        let range = vertical ? (page.minX...page.maxX) : (page.minY...page.maxY)
        guard range.contains(position) else { return nil }

        let edge = vertical ? page.minY : page.minX
        let outerSpace = edge - (vertical ? bounds.minY : bounds.minX)
        let direction: CGFloat = outerSpace >= 18 ? -1 : 1
        let depth = min(30, direction < 0 ? outerSpace : (vertical ? page.height : page.width))
        let middle = edge + direction * depth / 2
        let tip = vertical ? CGPoint(x: position, y: edge) : CGPoint(x: edge, y: position)
        let center = vertical ? CGPoint(x: position, y: middle) : CGPoint(x: middle, y: position)
        return MarkerLayout(tip: tip, center: center, depth: depth, direction: direction)
    }

    private func snapped(_ coordinate: CGFloat, axis: GuideAxis) -> Double {
        let maximum = axis == .vertical ? pageSize.width : pageSize.height
        let position = min(maximum, max(0, coordinate))
        var steps: [CGFloat] = []
        if aids.snapGuidesToGrid == true { steps.append(CGFloat(aids.gridSpacing)) }
        if aids.snapGuidesToRuler == true { steps.append(CanvasRulers.tickStep(atScale: viewport.scale)) }
        let candidates = steps.map { (position / $0).rounded() * $0 }
            .filter { (0...maximum).contains($0) }
        let closest = candidates.min { abs($0 - position) < abs($1 - position) }
        if let closest, abs(closest - position) * viewport.scale <= 8 { return Double(closest) }
        return Double(position)
    }
}
