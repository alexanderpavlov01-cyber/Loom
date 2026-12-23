import Foundation
import LoomGeometry
import LoomCore

struct LoomBlendingGlassRole: Equatable {
    let isBoundary: Bool
    let isBlocked: Bool
    let hasGlass: Bool
    let isInteractive: Bool
    let paintsBetweenMembers: Bool

    static func resolve(_ e: Element, declaresBackground: Bool, stacked: @autoclosure () -> Bool) -> Self {
        let s = e.style
        let glass = GlassStyle.field(s.backdrop, "material")?.text == "glass"
        let clipsGlass = glass && GlassStyle.field(s.backdrop, "clip")?.isTruthy == true
        let drawnCornersClip = GlassStyle.field(s.corners, "curve")?.text == "drawn"
        let keyframes = s.keyframes?.values
        let hasMotionKeyframes = keyframes.map { tracks in
            tracks["opacity"] != nil || tracks["scale"] != nil || tracks["scaleX"] != nil ||
                tracks["scaleY"] != nil || tracks["rotation"] != nil || tracks["x"] != nil || tracks["y"] != nil
        } ?? false
        let hasBackgroundKeyframes = s.keyframes?.colors["background"] != nil
        let hasBlurKeyframes = keyframes?["blur"] != nil
        let hasShadowKeyframes = keyframes?["shadowOpacity"] != nil
        let isBlocked = s.hidden || s.clip || drawnCornersClip || clipsGlass ||
            s.mask != .null || s.maskContent || s.shader != .null ||
            s.opacity < 1 || hasMotionKeyframes ||
            s.scale != 1 || s.scaleX != 1 || s.scaleY != 1 || s.rotation != 0 ||
            s.rotation3D != .null || s.transform != .null || s.anchor != .null || s.cube != .null ||
            declaresBackground || s.background != nil || s.hoverColor != nil || s.pressColor != nil || hasBackgroundKeyframes ||
            s.gradient != .null || (!glass && s.backdrop != .null) || s.blur != 0 || hasBlurKeyframes || !s.blend.isEmpty ||
            s.borderWidth != 0 || s.borderSides != .null || s.dash != .null || s.stroke != .null ||
            s.shadow != 0 || s.shadowStyle != .null || hasShadowKeyframes ||
            s.rasterize != .null || s.particles != .null || s.replicate != .null || !s.pathData.isEmpty ||
            s.aboveNatives || s.belowNatives || stacked() ||
            s.physics != .null || s.body != .null ||
            e.kind.isScroll || e.kind == .list || e.kind == .hlist || s.pager || e.kind == .particles
        let paintsBetweenMembers: Bool
        switch e.kind {
        case .rect, .circle, .divider, .image, .svg: paintsBetweenMembers = true
        default: paintsBetweenMembers = false
        }
        return LoomBlendingGlassRole(isBoundary: s.glassGroup >= 0, isBlocked: isBlocked,
                                    hasGlass: glass, isInteractive: GlassInteraction.isInteractive(e), paintsBetweenMembers: paintsBetweenMembers)
    }

    func blocksChildren(blocked: Bool, joined: Bool) -> Bool {
        blocked || isBlocked || isInteractive || paintsBetweenMembers || (hasGlass && !joined)
    }
}

enum GlassGroupLayout {
    static func conflicts(_ placed: CGRect, with frame: CGRect, spacing: CGFloat) -> Bool {
        let gap = spacing + 0.5
        return !placed.isNull && placed.insetBy(dx: -gap, dy: -gap).intersects(frame)
    }

    static func scaled(_ frame: CGRect, around anchor: CGPoint, by scale: CGFloat) -> CGRect {
        guard scale != 1 else { return frame }
        return CGRect(x: anchor.x + (frame.minX - anchor.x) * scale,
                      y: anchor.y + (frame.minY - anchor.y) * scale,
                      width: frame.width * scale, height: frame.height * scale)
    }

    static func canPool(_ e: Element, backdrop: Value) -> Bool {
        if GlassStyle.field(backdrop, "clip")?.isTruthy == true || GlassInteraction.isInteractive(e) { return false }
        if case .record = e.style.mask { return false }
        return true
    }

    static func isPlainGlassGroupLeaf(_ e: Element) -> Bool {
        !e.kind.isTransparent && e.children.isEmpty && e.style.backdrop == .null && e.style.glassGroup < 0
    }
}

protocol GlassLayerTree {
    associatedtype Node: AnyObject
    func children(of node: Node) -> [Node]
    func frame(of node: Node, in root: Node) -> CGRect
    func isHidden(_ node: Node) -> Bool
    func draws(_ node: Node) -> Bool
    func isContainer(_ node: Node) -> Bool
    func clips(_ node: Node) -> Bool
    func isDescendant(_ node: Node, of ancestor: Node) -> Bool
}

extension GlassLayerTree {
    func occluded(_ target: Node, frame: CGRect, in root: Node, hosts: Set<ObjectIdentifier>, members: Set<ObjectIdentifier>) -> Bool {
        func visit(_ node: Node) -> Bool? {
            if node === target { return false }
            if isHidden(node) || hosts.contains(ObjectIdentifier(node)) { return nil }
            let bounds = self.frame(of: node, in: root)
            if !members.contains(ObjectIdentifier(node)), draws(node), bounds.intersects(frame) { return true }
            guard isContainer(node) else { return nil }
            if clips(node), !bounds.intersects(frame), !isDescendant(target, of: node) { return nil }
            for child in children(of: node) {
                if let result = visit(child) { return result }
            }
            return nil
        }
        for child in children(of: root) {
            if let result = visit(child) { return result }
        }
        return true
    }
}
