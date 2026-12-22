import Foundation
import LoomGeometry
import LoomCore

enum GlassMediaPlacement {
    static func isInside(_ e: Element, _ ancestor: Element) -> Bool {
        var p: Element? = e.parent
        while let x = p {
            if x === ancestor { return true }
            p = x.parent
        }
        return false
    }

    static func unpressedFrame(_ frame: CGRect, center: CGPoint, translation: CGPoint, scale: CGSize) -> CGRect {
        guard scale.width != 0, scale.height != 0 else { return frame }
        return CGRect(x: center.x + (frame.minX - center.x - translation.x) / scale.width,
                      y: center.y + (frame.minY - center.y - translation.y) / scale.height,
                      width: frame.width / scale.width, height: frame.height / scale.height)
    }

    static func offset(at position: CGPoint, center: CGPoint, scale: CGSize, translation: CGPoint) -> CGPoint {
        CGPoint(x: (scale.width - 1) * (position.x - center.x) + translation.x,
                y: (scale.height - 1) * (position.y - center.y) + translation.y)
    }
}
