import Foundation
import LoomGeometry
import LoomCore

public struct LoomCompactSegmentStyle: Equatable {
    let height: CGFloat
    let fontSize: CGFloat
    let minimumSlotWidth: CGFloat
    let titleInset: CGFloat
    let selectionInset: CGFloat
    let springDuration: TimeInterval
    let track: ColorRef
    let selection: ColorRef
    let inactiveText: ColorRef
    let rightToLeft: Bool

    public init(height: CGFloat, fontSize: CGFloat, minimumSlotWidth: CGFloat, titleInset: CGFloat,
                selectionInset: CGFloat, springDuration: TimeInterval, track: ColorRef, selection: ColorRef, inactiveText: ColorRef,
                rightToLeft: Bool = false) {
        self.height = height
        self.fontSize = fontSize
        self.minimumSlotWidth = minimumSlotWidth
        self.titleInset = titleInset
        self.selectionInset = selectionInset
        self.springDuration = springDuration
        self.track = track
        self.selection = selection
        self.inactiveText = inactiveText
        self.rightToLeft = rightToLeft
    }

    func slotWidths(_ labelSizes: [CGSize]) -> [CGFloat] {
        labelSizes.map { max(minimumSlotWidth, ceil($0.width) + titleInset * 2) }
    }
}

enum LoomSegmentsGeometry {
    static let height: CGFloat = 40
    static let compactHeight: CGFloat = 30
    static let lensInset: CGFloat = 3
    static let itemInset: CGFloat = 16
    static let overlappingItemInset: CGFloat = 12
    static let itemOverlap: CGFloat = 8
    static let iconSize: CGFloat = 18
    static let iconTitleSpacing: CGFloat = 2
    static let iconSpacing: CGFloat = 1

    static func iconsExtent(_ count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return iconTitleSpacing + CGFloat(count) * iconSize + CGFloat(count - 1) * iconSpacing
    }

    static func iconX(textWidth: CGFloat, index: Int) -> CGFloat {
        textWidth + iconTitleSpacing + CGFloat(index) * (iconSize + iconSpacing)
    }

    static func itemSize(text: CGSize, iconCount: Int) -> CGSize {
        guard iconCount > 0 else { return text }
        return CGSize(width: text.width + iconsExtent(iconCount), height: max(text.height, iconSize))
    }

    static func overlappingFrames(labelWidths: [CGFloat], height: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        return labelWidths.map { labelWidth in
            let frame = CGRect(x: x, y: 0, width: labelWidth + overlappingItemInset * 2, height: height)
            x = frame.maxX - itemOverlap
            return frame
        }
    }

    static func nearestSlot(to x: CGFloat, frames: [CGRect]) -> Int? {
        frames.indices.min { abs(frames[$0].midX - x) < abs(frames[$1].midX - x) }
    }

    static func slotWidths(itemWidths: [CGFloat], availableWidth: CGFloat, paddingAllowance: CGFloat) -> [CGFloat]? {
        if itemWidths.isEmpty { return [] }
        let totalWidth = itemWidths.reduce(0, +)
        if totalWidth > availableWidth + paddingAllowance { return nil }
        let exactWidths: [CGFloat]
        if totalWidth > availableWidth {
            let paddingReduction = (totalWidth - availableWidth) / CGFloat(itemWidths.count)
            exactWidths = itemWidths.map { $0 - paddingReduction }
        } else {
            var remainingWidth = availableWidth
            var remainingCount = itemWidths.count
            var commonWidth = availableWidth
            for itemWidth in itemWidths.sorted(by: >) {
                commonWidth = remainingWidth / CGFloat(remainingCount)
                if itemWidth <= commonWidth { break }
                remainingWidth -= itemWidth
                remainingCount -= 1
            }
            exactWidths = itemWidths.map { max($0, commonWidth) }
        }
        var slotWidths: [CGFloat] = []
        var exactEdge: CGFloat = 0
        var edge: CGFloat = 0
        for (index, exactWidth) in exactWidths.enumerated() {
            exactEdge += exactWidth
            let nextEdge = index == exactWidths.count - 1 ? availableWidth : exactEdge.rounded()
            slotWidths.append(nextEdge - edge)
            edge = nextEdge
        }
        return slotWidths
    }

    static func isTinted(_ backdrop: Value) -> Bool {
        guard let tint = GlassStyle.field(backdrop, "tint") else { return false }
        return tint != .null
    }

    static func glass(_ v: Value) -> Value {
        var fields: [String: Value] = [:]
        if case let .record(r) = v { fields = r.dictionary }
        fields["material"] = .string("glass")
        if fields["radius"] == nil && fields["cornerRadius"] == nil { fields["radius"] = .int(999) }
        return .record(fields)
    }

    static func selectionFrame(at position: CGFloat, slots: [CGRect]) -> CGRect {
        let clamped = min(max(position, 0), CGFloat(slots.count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, slots.count - 1)
        let progress = clamped - CGFloat(lower)
        let minX = slots[lower].minX + (slots[upper].minX - slots[lower].minX) * progress
        let width = slots[lower].width + (slots[upper].width - slots[lower].width) * progress
        return CGRect(x: minX, y: slots[lower].minY, width: width, height: slots[lower].height)
    }

    static func position(forCenterX x: CGFloat, slots: [CGRect]) -> CGFloat {
        let direction: CGFloat = (slots.first?.midX ?? 0) > (slots.last?.midX ?? 0) ? -1 : 1
        let centers = slots.map { $0.midX * direction }
        let position = x * direction
        for index in 0 ..< max(centers.count - 1, 0) where position < centers[index + 1] {
            return CGFloat(index) + max(0, position - centers[index]) / (centers[index + 1] - centers[index])
        }
        return CGFloat(max(centers.count - 1, 0))
    }

    static func hit(_ p: CGPoint, slots: [CGRect], compact: Bool, overlapping: Bool, rightToLeft: Bool) -> Int? {
        guard !slots.isEmpty else { return nil }
        if compact { return slots.firstIndex { p.x >= $0.minX && p.x < $0.maxX } }
        if overlapping { return nearestSlot(to: p.x, frames: slots) }
        return slots.firstIndex { rightToLeft ? p.x >= $0.minX : p.x < $0.maxX } ?? slots.count - 1
    }

    static func wheelOffset(_ current: CGFloat, maximum: CGFloat, deltaX: CGFloat, deltaY: CGFloat, shift: Bool, rightToLeft: Bool) -> CGFloat? {
        let delta = shift && deltaX == 0 ? deltaY : deltaX
        guard maximum > 0, delta != 0, abs(delta) >= abs(deltaY) else { return nil }
        return current - delta * (rightToLeft ? -1 : 1)
    }
}

struct GlassSegmentLayout {
    let width: CGFloat
    let controlHeight: CGFloat
    let labelSizes: [CGSize]
    let compactStyle: LoomCompactSegmentStyle?
    let overlapping: Bool
    let rightToLeft: Bool
    var scrollOffset: CGFloat

    private var slotInset: CGFloat { compactStyle == nil ? LoomSegmentsGeometry.lensInset : 0 }
    private var availableWidth: CGFloat { max(0, width - slotInset * 2) }

    private var slotWidths: [CGFloat] {
        if let compactStyle { return compactStyle.slotWidths(labelSizes) }
        let itemWidths = labelSizes.map { $0.width + LoomSegmentsGeometry.itemInset * 2 }
        return LoomSegmentsGeometry.slotWidths(itemWidths: itemWidths, availableWidth: availableWidth, paddingAllowance: LoomSegmentsGeometry.lensInset * 2) ?? itemWidths
    }

    var maximumScrollOffset: CGFloat { overlapping ? 0 : max(0, slotWidths.reduce(0, +) - availableWidth) }

    var slotFrames: [CGRect] {
        if overlapping {
            let frames = LoomSegmentsGeometry.overlappingFrames(labelWidths: labelSizes.map(\.width), height: controlHeight)
            return rightToLeft ? frames.map { CGRect(x: width - $0.maxX, y: $0.minY, width: $0.width, height: $0.height) } : frames
        }
        var x = slotInset - scrollOffset
        return slotWidths.map { width in
            let leading = rightToLeft ? self.width - x - width : x
            let slot = CGRect(x: leading, y: slotInset, width: width, height: controlHeight - slotInset * 2)
            x += width
            return slot
        }
    }

    mutating func revealSelection(at position: CGFloat) {
        guard !overlapping else { return }
        let slots = slotFrames
        guard !slots.isEmpty else { return }
        let slot = LoomSegmentsGeometry.selectionFrame(at: position, slots: slots)
        let leading = rightToLeft ? width - slot.maxX : slot.minX
        if leading < slotInset || slot.width > availableWidth {
            scrollOffset += leading - slotInset
        } else if leading + slot.width > width - slotInset {
            scrollOffset += leading + slot.width - width + slotInset
        }
    }
}

struct GlassSegmentTracking {
    let start: CGPoint
    let pressedIndex: Int
    let startOffset: CGFloat
    let canScroll: Bool
    let slots: [CGRect]
    var position: CGFloat
    var moved = false

    enum Drag: Equatable {
        case none
        case select(animated: Bool)
        case scroll(CGFloat)
    }

    mutating func drag(to p: CGPoint, bounds: CGRect, compact: Bool, selectedIndex: Int?, rightToLeft: Bool) -> Drag {
        let outside = compact && !bounds.insetBy(dx: -24, dy: -24).contains(p)
        moved = moved || abs(p.x - start.x) > 2 || outside
        if outside, !canScroll {
            let previous = position
            if let selectedIndex { position = CGFloat(selectedIndex) }
            return position == previous ? .none : .select(animated: true)
        }
        guard moved else { return .none }
        if canScroll { return .scroll(startOffset + (start.x - p.x) * (rightToLeft ? -1 : 1)) }
        position = LoomSegmentsGeometry.position(forCenterX: slots[pressedIndex].midX + p.x - start.x, slots: slots)
        return .select(animated: false)
    }

    enum Release: Equatable {
        case scrolled
        case invalid
        case cancel
        case select(Int, changed: Bool, notify: Bool)
    }

    func release(at p: CGPoint, bounds: CGRect, compact: Bool, overlapping: Bool, selectedIndex: Int?) -> Release {
        if canScroll && moved { return .scrolled }
        guard let index = Int(exactly: position.rounded()), slots.indices.contains(index) else { return .invalid }
        let accepts = compact ? bounds.insetBy(dx: -24, dy: -24).contains(p) : overlapping || moved || bounds.contains(p)
        guard accepts else { return .cancel }
        let changed = index != selectedIndex
        return .select(index, changed: changed, notify: !overlapping || !moved || changed)
    }
}

enum LoomSegmentsTransition: Equatable {
    case immediate
    case easeOut(TimeInterval)
    case spring(TimeInterval)
}

struct GlassLensMotion {
    static let growDuration: TimeInterval = 0.3
    static let travelDelay: TimeInterval = 0.1
    static let travelDuration: TimeInterval = 0.4
    static let minimumLift: TimeInterval = 0.35
    static let dropDuration: TimeInterval = 0.45

    enum Step: Equatable {
        case direct(Bool)
        case grow(CGRect)
        case move
        case wait
        case hold(TimeInterval)
        case release(LoomSegmentsTransition)
        case rest
    }

    private(set) var started: TimeInterval?
    private var resting: CGRect?

    var isLifted: Bool { started != nil }

    mutating func update(selection: CGRect?, lifted: Bool, direct: Bool, travelling: Bool, dropping: Bool,
                         transition: LoomSegmentsTransition, now: @autoclosure () -> TimeInterval) -> Step {
        if direct {
            started = lifted ? (started ?? now()) : nil
            return .direct(lifted)
        }
        if lifted {
            if started == nil {
                started = now()
                if let resting, let target = selection, abs(resting.midX - target.midX) > 1 {
                    return .grow(resting)
                }
            }
            return travelling ? .wait : .move
        }
        guard let started else { return .rest }
        let remaining = Self.minimumLift - (now() - started)
        if remaining > 0 { return dropping ? .wait : .hold(remaining) }
        self.started = nil
        return .release(transition == .immediate ? .spring(Self.dropDuration) : transition)
    }

    mutating func drop() { started = nil }

    mutating func frame(_ selection: CGRect?, lifted: Bool) -> CGRect? {
        guard let selection, selection.width > 0, selection.height > 0 else { return nil }
        if lifted { return selection.insetBy(dx: -10, dy: -8) }
        resting = selection
        return selection
    }
}
