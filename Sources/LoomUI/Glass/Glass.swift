import Foundation
import LoomGeometry
import LoomCore

struct LoomGlassKey: Hashable {
    let dark: Bool
    let tint: [CGFloat]
    var shaped = false
}

struct GlassStyle {
    let radius: CGFloat
    let tint: Value?
    let alpha: CGFloat?
    let customTint: Bool
    let appearance: String?
    let shadow: Bool
    let border: Bool
    let forceBlur: Bool

    static func field(_ v: Value, _ name: String) -> Value? {
        guard case let .record(r) = v else { return nil }
        return r[name]
    }

    init(_ value: Value, cornerRadius: CGFloat) {
        func field(_ name: String) -> Value? {
            guard let v = Self.field(value, name), v != .null else { return nil }
            return v
        }
        radius = (field("radius")?.asDouble ?? field("cornerRadius")?.asDouble).map { CGFloat($0) }
            ?? (cornerRadius > 0 ? cornerRadius : 16)
        tint = field("tint")
        alpha = field("tintAlpha")?.asDouble.map { CGFloat($0) }
        customTint = tint != nil && field("customTint")?.isTruthy == true
        appearance = field("appearance")?.text
        shadow = field("shadow")?.isTruthy ?? true
        border = field("border")?.isTruthy ?? true
        forceBlur = field("forceBlur")?.isTruthy ?? false
    }

    func hostedAppearance(backgroundLightness: @autoclosure () -> CGFloat) -> String? {
        switch appearance {
        case "dark", "light": return appearance
        case "chrome": return backgroundLightness() < 0.5 ? "dark" : "light"
        default: return nil
        }
    }

    static func components(_ value: Value) -> [CGFloat]? {
        guard let list = value.asList, list.count == 3 || list.count == 4 else { return nil }
        return list.map { CGFloat(max(0, min(1, $0.asDouble ?? 0))) }
    }

    static func metrics(_ size: CGSize) -> (bleed: CGFloat, refraction: CGFloat, refractionHeight: CGFloat) {
        let s = min(size.width, size.height)
        return (s * 0.35, -min(s / 2, 60), min(s / 4, 20))
    }

    static func clampedRadius(_ radius: CGFloat, size: CGSize) -> CGFloat {
        max(0, min(radius, min(size.width, size.height) / 2))
    }

    static func heldSize(_ current: CGSize, target: CGSize) -> CGSize {
        CGSize(width: max(current.width, target.width), height: max(current.height, target.height))
    }

    static func nearViewport(_ e: Element, visible: CGRect, margin: CGFloat, rootFrame: @autoclosure () -> CGRect) -> Bool {
        var rect = CGRect(origin: .zero, size: e.frame.size)
        var x = e
        while let p = x.layoutParent {
            rect.origin.x += x.frame.minX
            rect.origin.y += x.frame.minY
            if p.kind == .scroll {
                let viewport = CGRect(origin: p.scrollOffset, size: p.frame.size)
                return rect.intersects(viewport.insetBy(dx: -margin, dy: -margin))
            }
            x = p
        }
        return rootFrame().intersects(visible.insetBy(dx: -margin, dy: -margin))
    }
}
