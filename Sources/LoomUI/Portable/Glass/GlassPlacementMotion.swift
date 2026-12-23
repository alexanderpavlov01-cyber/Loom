import Foundation
import LoomGeometry

protocol GlassAnimationSource {
    var beginTime: TimeInterval { get }
    var timeOffset: TimeInterval { get }
    var installed: TimeInterval? { get }
    var childOffset: TimeInterval { get }
    var playsOnce: Bool { get }
    var spring: (mass: CGFloat, stiffness: CGFloat)? { get }
    var duration: TimeInterval { get }
    var curve: GlassTimingCurve { get }
    func localTime(_ time: TimeInterval) -> TimeInterval
}

struct GlassTimingCurve: Equatable {
    let p1: CGPoint
    let p2: CGPoint

    init(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) {
        p1 = CGPoint(x: CGFloat(x1), y: CGFloat(y1))
        p2 = CGPoint(x: CGFloat(x2), y: CGFloat(y2))
    }

    func remaining(at time: Double) -> Self {
        guard time > 0 else { return self }
        let end = CGPoint(x: 1, y: 1)
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        func rightCurve(at t: CGFloat) -> (start: CGPoint, first: CGPoint, second: CGPoint) {
            let left = mix(.zero, p1, t)
            let middle = mix(p1, p2, t)
            let right = mix(p2, end, t)
            let first = mix(middle, right, t)
            return (mix(mix(left, middle, t), first, t), first, right)
        }
        var low: CGFloat = 0, high: CGFloat = 1
        for _ in 0..<24 {
            let t = (low + high) / 2
            if rightCurve(at: t).start.x < CGFloat(time) { low = t } else { high = t }
        }
        let (offset, c1, c2) = rightCurve(at: (low + high) / 2)
        let x = 1 - offset.x, y = 1 - offset.y
        guard x > 0, abs(y) > 0.000001 else { return self }
        return Self(Float((c1.x - offset.x) / x), Float((c1.y - offset.y) / y),
                    Float((c2.x - offset.x) / x), Float((c2.y - offset.y) / y))
    }
}

struct LoomGlassPlacementMotion {
    let start: TimeInterval
    let duration: TimeInterval
    let timing: GlassTimingCurve
    private let installed: TimeInterval?
    private let beginTime: TimeInterval

    static func isGeometryPath(_ path: String) -> Bool {
        path == "position" || path.hasPrefix("position.") || path == "bounds" || path.hasPrefix("bounds.")
    }

    func matches(installation: TimeInterval?, beginTime: TimeInterval) -> Bool {
        if let installed { return installation == installed }
        return self.beginTime == beginTime
    }

    init?(_ animation: some GlassAnimationSource, now: TimeInterval, justInstalled: Bool) {
        guard animation.playsOnce else { return nil }
        installed = animation.installed
        beginTime = animation.beginTime
        let localNow = animation.localTime(now)
        let attachedAt = justInstalled ? nil : installed
        let outerStart = beginTime != 0 ? beginTime : attachedAt.map(animation.localTime) ?? localNow
        start = now + (outerStart - animation.timeOffset + animation.childOffset - localNow)
        if let spring = animation.spring {
            duration = 2 * .pi * sqrt(Double(spring.mass / spring.stiffness))
            timing = GlassTimingCurve(0.5, 1.133, 1, 1)
        } else {
            duration = animation.duration
            timing = animation.curve
        }
        guard start.isFinite, duration.isFinite, duration > 0, start + duration > now else { return nil }
    }

    func remaining(at now: TimeInterval) -> (duration: TimeInterval, curve: GlassTimingCurve)? {
        let elapsed = max(0, now - start)
        guard elapsed < duration else { return nil }
        return (duration - elapsed, timing.remaining(at: elapsed / duration))
    }
}

protocol GlassGeometrySample {
    var point: CGPoint { get }
    var size: CGSize { get }
    var rect: CGRect { get }
    var scalar: CGFloat? { get }
}

struct LoomGlassPlacementGeometry {
    var position: CGPoint
    var bounds: CGRect
    let anchor: CGPoint

    var origin: CGPoint {
        CGPoint(x: position.x - anchor.x * bounds.width, y: position.y - anchor.y * bounds.height)
    }

    mutating func sample(_ path: String?, from: (some GlassGeometrySample)?, presentation: Self?) {
        let scalar = from?.scalar
        switch path {
        case "position": position = from?.point ?? presentation?.position ?? position
        case "position.x": position.x = scalar ?? presentation?.position.x ?? position.x
        case "position.y": position.y = scalar ?? presentation?.position.y ?? position.y
        case "bounds": bounds = from?.rect ?? presentation?.bounds ?? bounds
        case "bounds.size": bounds.size = from?.size ?? presentation?.bounds.size ?? bounds.size
        case "bounds.origin": bounds.origin = from?.point ?? presentation?.bounds.origin ?? bounds.origin
        case "bounds.size.width": bounds.size.width = scalar ?? presentation?.bounds.width ?? bounds.width
        case "bounds.size.height": bounds.size.height = scalar ?? presentation?.bounds.height ?? bounds.height
        case "bounds.origin.x": bounds.origin.x = scalar ?? presentation?.bounds.origin.x ?? bounds.origin.x
        case "bounds.origin.y": bounds.origin.y = scalar ?? presentation?.bounds.origin.y ?? bounds.origin.y
        default: break
        }
    }

    func adjust(_ frame: inout CGRect, relativeTo model: Self, member: Bool) {
        let dw = bounds.width - model.bounds.width, dh = bounds.height - model.bounds.height
        frame.origin.x += position.x - model.position.x - model.anchor.x * dw
        frame.origin.y += position.y - model.position.y - model.anchor.y * dh
        if member {
            frame.size.width += dw
            frame.size.height += dh
        } else {
            frame.origin.x -= bounds.minX - model.bounds.minX
            frame.origin.y -= bounds.minY - model.bounds.minY
        }
    }
}
