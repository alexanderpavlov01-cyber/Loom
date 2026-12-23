import Foundation
import LoomGeometry
import LoomCore

enum LoomGlassWaveMode: Float {
    case plain = 0, glass = 1, flat = 2
}

enum LoomGlassWaveDrawing {
    static let sampleCount = 128
    static let displacementAmount: Float = 32
    static let style: [Float] = [0.35, 0.5, 0, 0, 0.55, 0.5, 0, 0, 1, 0, 1, 0.3]
    static let rim: [Float] = [0.3, 1, 0.35, 0, 0.3, 1, 0.55, 0, 0.3, 1, 1, 0]
    static let discRim: [Float] = [0.3, 1, 0.15, 0, 0.3, 1, 0.3, 0, 0.3, 1, 1, 0]

    struct Slot {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }

    static func uniforms(colors: [Float], size: CGSize, slot: Slot, mode: LoomGlassWaveMode, dark: Bool, crests: Int, disc: Bool = false) -> [Float] {
        let surface: [Float] = disc ? style.dropLast() + [dark ? 0.82 : 0.685] : style
        let parameters: [Float] = [
            Float(size.width), Float(size.height), Float(slot.width), Float(slot.height),
            Float(size.width * 2), Float(size.width / CGFloat(sampleCount - 1)), disc && mode != .glass ? 0 : 0.07, Float(LoomGlassWaveSpec.shadowBlur),
            Float(LoomGlassWaveSpec.shadowDrop), dark ? 0.45 : 1, Float(LoomGlassWaveSpec.rimWidth), 20,
            10, displacementAmount, mode.rawValue, Float(3 - crests),
            Float(slot.x), Float(slot.y), disc ? 1 : 0, 0,
        ]
        return colors + surface + (disc ? discRim : rim) + parameters
    }
}

enum GlassWaveAtlasLayout {
    static let edge = 1
    static let phases = 3
    static let largestSide = 16384

    static func layout(_ sizes: [(width: Int, height: Int)]) -> (width: Int, height: Int, slots: [[LoomGlassWaveDrawing.Slot]]) {
        let widest = (sizes.map(\.width).max() ?? 0) + 4 * edge
        var slots: [[LoomGlassWaveDrawing.Slot]] = []
        var x = 0, y = 0, row = 0
        for _ in 0 ..< phases {
            var frame: [LoomGlassWaveDrawing.Slot] = []
            for size in sizes {
                let width = size.width + 2 * edge, height = size.height + 2 * edge
                if x > 0, x + width > widest {
                    x = 0
                    y += row
                    row = 0
                }
                frame.append(.init(x: x + edge, y: y + edge, width: size.width, height: size.height))
                x += width
                row = max(row, height)
            }
            slots.append(frame)
            x = 0
            y += row
            row = 0
        }
        return (widest, y, slots)
    }
}

struct GlassWavePlayback {
    static let colorDuration = 0.3

    private(set) var spec = LoomGlassWaveSpec()
    private(set) var model: LoomGlassWaveModel?
    private(set) var disc: LoomGlassDiscModel?
    private var rawLevel = Double.nan
    private(set) var dark = false
    private(set) var fade: (from: [Float], elapsed: Double)?

    func mode(hasBackdrop: Bool) -> LoomGlassWaveMode {
        spec.flat ? .flat : hasBackdrop ? .glass : .plain
    }

    func animates(reducedMotion: @autoclosure () -> Bool, active: @autoclosure () -> Bool) -> Bool {
        guard !spec.flat, !reducedMotion() else { return false }
        return disc.map { !$0.settled } ?? (spec.animated && active())
    }

    mutating func configure(_ next: LoomGlassWaveSpec, dark: Bool, level: Double) -> Bool {
        let fresh = model == nil || next.seed != spec.seed || next.crests != spec.crests
        let changed = fresh || next != spec || dark != self.dark
        if fresh { model = LoomGlassWaveModel(crests: next.crests, seed: next.seed) }
        if next.disc == nil { disc = nil } else if disc == nil || fresh { disc = LoomGlassDiscModel(seed: next.seed) }
        disc?.setActive(next.animated)
        spec = next
        self.dark = dark
        if fresh || level != rawLevel {
            rawLevel = level
            model?.setLevel(CGFloat(level) / next.maxLevel)
            disc?.setLevel(CGFloat(level) / next.maxLevel)
        }
        return changed
    }

    mutating func recolor(from shown: [Float], animated: Bool) {
        fade = animated && !shown.isEmpty ? (shown, 0) : nil
    }

    mutating func step(_ seconds: Double, animates: Bool) -> Bool {
        var refresh = false
        let seconds = seconds > 0 ? min(0.05, seconds) : 1 / 60
        if animates {
            if disc != nil { disc?.advance(by: CGFloat(seconds)) } else { model?.advance(by: CGFloat(seconds)) }
            if disc?.settled == true { refresh = true }
        }
        if let current = fade {
            let elapsed = current.elapsed + seconds
            fade = elapsed >= Self.colorDuration ? nil : (current.from, elapsed)
            if fade == nil { refresh = true }
        }
        return refresh
    }

    func colors(toward target: [Float]) -> [Float] {
        guard let fade, fade.from.count == target.count else { return target }
        let k = Float(min(1, fade.elapsed / Self.colorDuration))
        return zip(fade.from, target).map { $0 + ($1 - $0) * k }
    }
}
