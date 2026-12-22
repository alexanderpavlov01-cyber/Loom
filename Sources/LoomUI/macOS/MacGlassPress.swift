import AppKit
import LoomCore

extension LoomSpring {
    static let liftOn = LoomSpring(mass: 1.36, stiffness: 568, damping: 39.7)
    static let liftOff = LoomSpring(mass: 2, stiffness: 460, damping: 21.8)

    static let pressScale: LoomSpring = {
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = 5
        spring.stiffness = 900
        spring.damping = 88
        let rate = spring.settlingDuration / 0.3
        return LoomSpring(mass: 5, stiffness: 900 * rate * rate, damping: 88 * rate)
    }()
}

final class LoomGlassTouch {
    weak var element: Element?
    weak var view: LoomView?
    let start: CGPoint
    let external: ((Element, CATransform3D?, LoomGlassPressMotion) -> Bool)?
    static let key = "loom.glassPress"

    init(element: Element, start: CGPoint, external: ((Element, CATransform3D?, LoomGlassPressMotion) -> Bool)? = nil) {
        self.element = element
        self.start = start
        self.external = external
    }

    static func isInteractive(_ e: Element) -> Bool { GlassInteraction.isInteractive(e) }
    static func target(_ e: Element) -> Element? { GlassInteraction.target(e) }

    static func transform(size: CGSize, tracking: Bool, stretch: CGPoint) -> CATransform3D {
        let press = GlassInteraction.transform(size: size, tracking: tracking, stretch: stretch)
        var result = CATransform3DMakeScale(press.m11, press.m22, 1)
        result.m41 = press.m41
        result.m42 = press.m42
        return result
    }

    static func apply(_ l: LoomLayer, _ press: CATransform3D?, spring: LoomSpring?) {
        l.pressTransform = press
        let style = l.owner.flatMap { Renderer.localTransform($0, $0.style, pose: true) } ?? CATransform3DIdentity
        let target = press.map { CATransform3DConcat(style, $0) } ?? style
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = l.presentation()?.transform ?? l.transform
        l.removeAnimation(forKey: key)
        l.transform = target
        if let spring, !CATransform3DEqualToTransform(from, target) {
            let curve = LoomCurve(kind: .spring(mass: Double(spring.mass), stiffness: Double(spring.stiffness), damping: Double(spring.damping)), duration: 0, delay: 0)
            let a = curve.animation(keyPath: "transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: target))
            a.fillMode = .both
            l.add(a, forKey: key)
        }
        CATransaction.commit()
        if let tier = l.surface?.hostedGlass?.group {
            Renderer.pressGlassMembers(of: l, in: tier, transform: press ?? CATransform3DIdentity, spring: spring)
        }
    }

    @discardableResult
    func update(_ p: CGPoint, tracking: Bool, animated: Bool) -> Bool {
        guard let e = element else { return false }
        if let external {
            let stretch = tracking ? CGPoint(x: p.x - start.x, y: p.y - start.y) : .zero
            let press = tracking ? Self.transform(size: e.frame.size, tracking: true, stretch: stretch) : nil
            let motion: LoomGlassPressMotion = animated ? (tracking ? .liftOn : .liftOff) : .immediate
            return external(e, press, motion)
        }
        guard let l = e.renderObject as? LoomLayer else {
            if !tracking { view?.followGlassPress(e, press: nil, spring: nil) }
            return true
        }
        if LoomMetalGlass.usable, Self.isInteractive(e), let view, l.surface?.metalGlass != nil {
            view.renderer.metalPress(l, local: l.convert(p, from: view.content), tracking: tracking)
            return true
        }
        let stretch = tracking ? CGPoint(x: p.x - start.x, y: p.y - start.y) : .zero
        let press = tracking && Self.isInteractive(e) ? Self.transform(size: l.bounds.size, tracking: true, stretch: stretch) : nil
        let spring: LoomSpring? = animated ? (tracking ? .liftOn : .liftOff) : nil
        LoomGlassTouch.apply(l, press, spring: spring)
        view?.followGlassPress(e, press: press, spring: spring)
        return true
    }
}

extension LoomView {
    @discardableResult
    public func pressGlass(id: String, transform: CATransform3D, spring: LoomSpring?) -> Bool {
        guard let element = glassElement(id: id), let layer = element.renderObject as? LoomLayer, let glass = layer.surface?.hostedGlass else { return false }
        if let tier = glass.group {
            Renderer.pressGlassMembers(of: layer, in: tier, transform: transform, spring: spring)
        } else {
            LoomGlassTouch.apply(layer, CATransform3DIsIdentity(transform) ? nil : transform, spring: spring)
        }
        followGlassPress(element, press: CATransform3DIsIdentity(transform) ? nil : transform, spring: spring)
        return true
    }
}

final class LoomPressedGlass {
    weak var element: Element?
    weak var layer: CALayer?
    var press: CATransform3D
    let views = NSHashTable<NSView>.weakObjects()

    init(element: Element, layer: CALayer, press: CATransform3D) {
        self.element = element
        self.layer = layer
        self.press = press
    }
}

extension LoomView {
    func followGlassPress(_ glass: Element, press: CATransform3D?, spring: LoomSpring?) {
        let id = ObjectIdentifier(glass)
        let entry: LoomPressedGlass?
        let inside: [NSView]
        if let press, let layer = glass.renderObject as? CALayer {
            let pressed: LoomPressedGlass
            if let existing = pressedGlass[id], existing.element === glass {
                pressed = existing
            } else {
                pressed = LoomPressedGlass(element: glass, layer: layer, press: press)
                for e in renderer.controls.values where GlassMediaPlacement.isInside(e, glass) {
                    if let view = nativeView(for: e) { pressed.views.add(view) }
                }
            }
            pressed.layer = layer
            pressed.press = press
            pressedGlass[id] = pressed
            entry = pressed
            inside = pressed.views.allObjects
        } else {
            guard let removed = pressedGlass.removeValue(forKey: id) else { return }
            entry = nil
            inside = removed.views.allObjects
        }
        for view in inside { followPress(view, entry, spring: spring) }
    }

    func dropReleasedGlass() {
        for (key, entry) in pressedGlass where entry.element == nil || entry.layer == nil {
            pressedGlass[key] = nil
            for view in entry.views.allObjects { followPress(view, nil, spring: nil) }
        }
    }

    func pressedGlass(over e: Element) -> LoomPressedGlass? {
        var p: Element? = e.parent
        while let x = p {
            if let entry = pressedGlass[ObjectIdentifier(x)], entry.element === x, entry.layer != nil { return entry }
            p = x.parent
        }
        return nil
    }

    func unpressedFrame(_ r: CGRect, by glass: LoomPressedGlass, in content: CALayer?) -> CGRect {
        let p = glass.press
        guard let l = glass.layer, let parent = l.superlayer else { return r }
        let space = content ?? renderer.root
        let (c, t) = LoomView.pressGeometry(l, parent, p, in: space)
        return GlassMediaPlacement.unpressedFrame(r, center: c, translation: t, scale: CGSize(width: p.m11, height: p.m22))
    }

    static func pressGeometry(_ l: CALayer, _ parent: CALayer, _ p: CATransform3D, in space: CALayer) -> (center: CGPoint, translation: CGPoint) {
        let c = space.convert(l.position, from: parent)
        let o = space.convert(CGPoint.zero, from: parent)
        let m = space.convert(CGPoint(x: p.m41, y: p.m42), from: parent)
        return (c, CGPoint(x: m.x - o.x, y: m.y - o.y))
    }

    func followPress(_ view: NSView, _ glass: LoomPressedGlass?, spring: LoomSpring?) {
        guard let layer = view.layer else { return }
        var target = CATransform3DIdentity
        if let glass, let l = glass.layer, let parent = l.superlayer, let space = layer.superlayer ?? view.superview?.layer {
            let p = glass.press
            let (c, t) = LoomView.pressGeometry(l, parent, p, in: space)
            let position = layer.position
            target.m11 = p.m11
            target.m22 = p.m22
            let offset = GlassMediaPlacement.offset(at: position, center: c, scale: CGSize(width: p.m11, height: p.m22), translation: t)
            target.m41 = offset.x
            target.m42 = offset.y
        }
        if spring == nil, CATransform3DEqualToTransform(layer.transform, target) { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = layer.presentation()?.transform ?? layer.transform
        if spring != nil { layer.removeAnimation(forKey: LoomGlassTouch.key) }
        layer.transform = target
        if let spring, !CATransform3DEqualToTransform(from, target) {
            let curve = LoomCurve(kind: .spring(mass: Double(spring.mass), stiffness: Double(spring.stiffness), damping: Double(spring.damping)), duration: 0, delay: 0)
            let a = curve.animation(keyPath: "transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: target))
            a.fillMode = .both
            layer.add(a, forKey: LoomGlassTouch.key)
        }
        CATransaction.commit()
    }
}
