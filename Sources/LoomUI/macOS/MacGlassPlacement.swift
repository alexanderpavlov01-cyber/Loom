import AppKit

private struct MacGlassAnimation: GlassAnimationSource {
    let outer: CAAnimation
    let geometry: CABasicAnimation
    let layer: CALayer

    var beginTime: TimeInterval { outer.beginTime }
    var timeOffset: TimeInterval { outer.timeOffset }
    var installed: TimeInterval? { LoomGlassPlacementMotion.installationTime(of: outer) }
    var childOffset: TimeInterval { outer is CAAnimationGroup ? geometry.beginTime - geometry.timeOffset : 0 }
    var duration: TimeInterval { geometry.duration }
    var playsOnce: Bool {
        !geometry.isAdditive && outer.speed == 1 && geometry.speed == 1 && !outer.autoreverses && !geometry.autoreverses &&
            outer.repeatCount == 0 && geometry.repeatCount == 0 && outer.repeatDuration == 0 && geometry.repeatDuration == 0
    }
    var spring: (mass: CGFloat, stiffness: CGFloat)? {
        guard let spring = geometry as? CASpringAnimation else { return nil }
        return (spring.mass, spring.stiffness)
    }
    var curve: GlassTimingCurve {
        guard let timing = geometry.timingFunction else { return GlassTimingCurve(0, 0, 1, 1) }
        var a: [Float] = [0, 0], b: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &a)
        timing.getControlPoint(at: 2, values: &b)
        return GlassTimingCurve(a[0], a[1], b[0], b[1])
    }

    func localTime(_ time: TimeInterval) -> TimeInterval { layer.convertTime(time, from: nil) }
}

private struct MacGlassSample: GlassGeometrySample {
    let value: NSValue
    var point: CGPoint { value.pointValue }
    var size: CGSize { value.sizeValue }
    var rect: CGRect { value.rectValue }
    var scalar: CGFloat? { (value as? NSNumber).map { CGFloat($0.doubleValue) } }
}

extension LoomGlassPlacementMotion {
    private static let installationKey = "loomGlassMotionInstallation"

    static func recordInstallation(of animation: CAAnimation, at time: CFTimeInterval) {
        animation.setValue(time, forKey: installationKey)
    }

    static func geometry(_ animation: CAAnimation) -> CABasicAnimation? {
        let child: CAAnimation
        if let group = animation as? CAAnimationGroup {
            guard let animations = group.animations, animations.count == 1 else { return nil }
            child = animations[0]
        } else {
            child = animation
        }
        guard let basic = child as? CABasicAnimation, let path = basic.keyPath, isGeometryPath(path) else { return nil }
        return basic
    }

    static func hasUnitLayerSpeed(from layer: CALayer) -> Bool {
        var current: CALayer? = layer
        while let layer = current {
            guard layer.speed == 1 else { return false }
            current = layer.superlayer
        }
        return true
    }

    static func installationTime(of animation: CAAnimation) -> CFTimeInterval? {
        animation.value(forKey: installationKey) as? Double
    }

    func matches(_ animation: CAAnimation) -> Bool {
        guard let geometry = Self.geometry(animation), !geometry.isAdditive,
              animation.speed == 1, geometry.speed == 1 else { return false }
        return matches(installation: Self.installationTime(of: animation), beginTime: animation.beginTime)
    }

    init?(_ outer: CAAnimation, geometry: CABasicAnimation, on layer: CALayer, now: CFTimeInterval, justInstalled: Bool) {
        self.init(MacGlassAnimation(outer: outer, geometry: geometry, layer: layer), now: now, justInstalled: justInstalled)
    }

    func transition(at now: CFTimeInterval) -> LoomGlassTransition? {
        guard let (duration, curve) = remaining(at: now) else { return nil }
        let timing = CAMediaTimingFunction(controlPoints: Float(curve.p1.x), Float(curve.p1.y), Float(curve.p2.x), Float(curve.p2.y))
        return LoomGlassTransition(duration: duration, timingFunction: timing)
    }
}

extension LoomGlassPlacementGeometry {
    init(_ layer: CALayer) {
        position = layer.position
        bounds = layer.bounds
        anchor = layer.anchorPoint
    }

    static func frame(_ layer: CALayer) -> CGRect {
        guard !CATransform3DIsIdentity(layer.transform) else { return layer.frame }
        let geometry = Self(layer)
        return CGRect(origin: geometry.origin, size: geometry.bounds.size)
    }

    mutating func sample(_ geometry: CABasicAnimation, on layer: CALayer, startsLater: Bool) {
        let from = startsLater ? geometry.fromValue as? NSValue : nil
        sample(geometry.keyPath, from: from.map(MacGlassSample.init), presentation: layer.presentation().map(Self.init))
    }
}

extension Renderer {
    func blendingGlassMotion(from member: CALayer, to group: CALayer, joining: Bool, now: CFTimeInterval)
        -> (motion: LoomGlassPlacementMotion, initialFrame: CGRect, layer: CALayer, key: String)? {
        guard LoomGlassPlacementMotion.hasUnitLayerSpeed(from: member) else { return nil }
        var initialFrame = joining ? Self.unpressedGlassFrame(member, in: group) : .zero
        var best: (motion: LoomGlassPlacementMotion, layer: CALayer, key: String)?
        var current: CALayer? = member
        while let layer = current, layer !== group {
            var sampled: LoomGlassPlacementGeometry?
            for key in layer.animationKeys() ?? [] {
                guard let outer = layer.animation(forKey: key), let geometry = LoomGlassPlacementMotion.geometry(outer) else { continue }
                let installed = LoomGlassPlacementMotion.installationTime(of: outer)
                if geometry.isAdditive || (installed == nil && (layer as? LoomLayer)?.mayMove == true) { return nil }
                let fresh = installed.map { $0 >= (glassMotionPassStart ?? .infinity) } ?? false
                guard joining || fresh else { continue }
                guard outer.speed == 1, geometry.speed == 1 else { return nil }
                guard let motion = LoomGlassPlacementMotion(outer, geometry: geometry, on: layer, now: now, justInstalled: fresh) else { continue }
                if best.map({ $0.motion.start + $0.motion.duration < motion.start + motion.duration }) ?? true {
                    best = (motion, layer, key)
                }
                if joining {
                    var start = sampled ?? LoomGlassPlacementGeometry(layer)
                    start.sample(geometry, on: layer, startsLater: fresh || now <= motion.start)
                    sampled = start
                }
            }
            if let sampled {
                sampled.adjust(&initialFrame, relativeTo: LoomGlassPlacementGeometry(layer), member: layer === member)
            }
            current = layer.superlayer
        }
        guard current === group, let best else { return nil }
        return (best.motion, joining ? snap(initialFrame) : .zero, best.layer, best.key)
    }
}
