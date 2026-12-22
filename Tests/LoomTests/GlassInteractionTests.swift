import Foundation
import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class GlassInteractionTests: XCTestCase {
    func testTintAndAppearanceDefaults() {
        let plain = GlassStyle(.null, cornerRadius: 0)
        XCTAssertEqual(plain.radius, 16)
        XCTAssertTrue(plain.border && plain.shadow)
        XCTAssertNil(plain.hostedAppearance(backgroundLightness: 0.4))
        let style = GlassStyle(.record(["appearance": .string("chrome"), "shadow": .bool(false), "border": .null,
                                        "radius": .int(7), "cornerRadius": .int(9), "tintAlpha": .double(0.25),
                                        "customTint": .bool(true), "tint": .string("accent")]), cornerRadius: 6)
        XCTAssertEqual(style.radius, 7)
        XCTAssertFalse(style.shadow)
        XCTAssertTrue(style.border && style.customTint)
        XCTAssertEqual(style.alpha, 0.25)
        XCTAssertEqual(style.hostedAppearance(backgroundLightness: 0.499), "dark")
        XCTAssertEqual(style.hostedAppearance(backgroundLightness: 0.5), "light")
        XCTAssertEqual(GlassStyle.components(.list([.int(-1), .double(0.3), .int(2)])), [0, 0.3, 1])
        XCTAssertNil(GlassStyle.components(.list([.int(1)])))
    }

    func testSizeMetricsAndHeldBounds() {
        let size = CGSize(width: 240, height: 120)
        let metrics = GlassStyle.metrics(size)
        XCTAssertEqual(metrics.refraction, -60)
        XCTAssertEqual(metrics.refractionHeight, 20)
        XCTAssertEqual(metrics.bleed, 42)
        XCTAssertEqual(GlassStyle.clampedRadius(999, size: size), 60)
        XCTAssertEqual(GlassStyle.heldSize(size, target: CGSize(width: 140, height: 180)), CGSize(width: 240, height: 180))
    }

    func testLiftAndStretchConserveAreaAndFollowTheDrag() {
        let size = CGSize(width: 120, height: 64)
        XCTAssertEqual(GlassInteraction.transform(size: size, tracking: false, stretch: .zero), .identity)
        let lift = GlassInteraction.transform(size: size, tracking: true, stretch: .zero)
        XCTAssertEqual(lift.m11, 1 + 4.0 / 120, accuracy: 0.000001)
        for x in stride(from: -200, through: 200, by: 25) {
            for y in stride(from: -100, through: 100, by: 25) {
                let press = GlassInteraction.transform(size: size, tracking: true, stretch: CGPoint(x: x, y: y))
                XCTAssertEqual(press.m11 * press.m22, lift.m11 * lift.m22, accuracy: 0.000001)
                XCTAssertGreaterThanOrEqual(press.m41 * CGFloat(x), 0)
                XCTAssertGreaterThanOrEqual(press.m42 * CGFloat(y), 0)
                XCTAssertLessThan(hypot(press.m41, press.m42), 24)
            }
        }
    }

    func testFollowedMediaRecoversFrameWithNonzeroOrigin() {
        let center = CGPoint(x: 17, y: 26)
        let translation = CGPoint(x: 6, y: -3)
        let scale = CGSize(width: 2, height: 0.5)
        let origin = CGPoint(x: 4, y: 6)
        let moved = GlassMediaPlacement.offset(at: origin, center: center, scale: scale, translation: translation)
        let frame = CGRect(x: origin.x + moved.x, y: origin.y + moved.y, width: 80, height: 20)
        let rect = GlassMediaPlacement.unpressedFrame(frame, center: center, translation: translation, scale: scale)
        XCTAssertEqual(rect, CGRect(x: 4, y: 6, width: 40, height: 40))
        XCTAssertEqual(GlassMediaPlacement.unpressedFrame(frame, center: center, translation: translation, scale: .zero), frame)
    }

    func testGroupSpacingAndInteractiveBoundaries() {
        let item = CGRect(x: 10, y: 10, width: 20, height: 20)
        XCTAssertFalse(GlassGroupLayout.conflicts(.null, with: item, spacing: 2))
        XCTAssertTrue(GlassGroupLayout.conflicts(item, with: item.offsetBy(dx: 22, dy: 0), spacing: 2))
        XCTAssertFalse(GlassGroupLayout.conflicts(item, with: item.offsetBy(dx: 23, dy: 0), spacing: 2))
        XCTAssertEqual(GlassGroupLayout.scaled(item, around: CGPoint(x: 20, y: 20), by: 1.5), CGRect(x: 5, y: 5, width: 30, height: 30))
        let role = LoomBlendingGlassRole(isBoundary: false, isBlocked: false, hasGlass: true, isInteractive: false, paintsBetweenMembers: false)
        XCTAssertFalse(role.blocksChildren(blocked: false, joined: true))
        XCTAssertTrue(role.blocksChildren(blocked: false, joined: false))
        XCTAssertTrue(role.blocksChildren(blocked: true, joined: true))
    }
}

final class GlassSegmentTests: XCTestCase {
    func testMirroredSlotsAndSelection() {
        let sizes = [CGSize(width: 27, height: 16), CGSize(width: 84, height: 16), CGSize(width: 48, height: 16)]
        for rtl in [false, true] {
            var layout = GlassSegmentLayout(width: 160, controlHeight: 40, labelSizes: sizes, compactStyle: nil,
                                            overlapping: false, rightToLeft: rtl, scrollOffset: 0)
            XCTAssertEqual(layout.maximumScrollOffset, 101)
            layout.revealSelection(at: 2)
            XCTAssertEqual(layout.scrollOffset, 101)
            let frames = layout.slotFrames
            XCTAssertEqual(rtl ? frames[2].minX : frames[2].maxX, rtl ? 3 : 157)
            let selection = LoomSegmentsGeometry.selectionFrame(at: 1.25, slots: frames)
            XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: selection.midX, slots: frames), 1.25, accuracy: 0.000001)
        }
    }

    func testDragScrollAndCancelledRelease() {
        let bounds = CGRect(x: 0, y: 0, width: 120, height: 40)
        let slots = [CGRect(x: 0, y: 0, width: 60, height: 40), CGRect(x: 60, y: 0, width: 60, height: 40)]
        let p = CGPoint(x: 30, y: 20)
        var drag = GlassSegmentTracking(start: p, pressedIndex: 0, startOffset: 0, canScroll: false, slots: slots, position: 0)
        XCTAssertEqual(drag.drag(to: CGPoint(x: 32, y: 20), bounds: bounds, compact: false, selectedIndex: 0, rightToLeft: false), .none)
        XCTAssertEqual(drag.drag(to: CGPoint(x: 90, y: 20), bounds: bounds, compact: false, selectedIndex: 0, rightToLeft: false), .select(animated: false))
        XCTAssertEqual(drag.release(at: p, bounds: bounds, compact: false, overlapping: false, selectedIndex: 0), .select(1, changed: true, notify: true))
        XCTAssertEqual(drag.release(at: CGPoint(x: 60, y: -30), bounds: bounds, compact: true, overlapping: false, selectedIndex: 0), .cancel)
        var scroll = GlassSegmentTracking(start: p, pressedIndex: 0, startOffset: 4, canScroll: true, slots: slots, position: 0)
        XCTAssertEqual(scroll.drag(to: CGPoint(x: 50, y: 0), bounds: bounds, compact: false, selectedIndex: 0, rightToLeft: true), .scroll(24))
        XCTAssertEqual(scroll.release(at: p, bounds: bounds, compact: false, overlapping: false, selectedIndex: 0), .scrolled)
    }

    func testOverlappingHitAndWheelDirection() {
        let frames = LoomSegmentsGeometry.overlappingFrames(labelWidths: [20, 60], height: 40)
        XCTAssertEqual(LoomSegmentsGeometry.hit(CGPoint(x: 40, y: 5), slots: frames, compact: false, overlapping: true, rightToLeft: false), 0)
        XCTAssertNil(LoomSegmentsGeometry.hit(CGPoint(x: -1, y: 0), slots: frames, compact: true, overlapping: false, rightToLeft: false))
        XCTAssertEqual(LoomSegmentsGeometry.wheelOffset(30, maximum: 60, deltaX: 0, deltaY: 5, shift: true, rightToLeft: true), 35)
        XCTAssertNil(LoomSegmentsGeometry.wheelOffset(30, maximum: 60, deltaX: 1, deltaY: 5, shift: false, rightToLeft: true))
    }
}

final class GlassOcclusionTests: XCTestCase {
    private final class Node {
        var frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        var hidden = false
        var clips = false
        var draws = false
        var children: [Node] = []
    }

    private struct Tree: GlassLayerTree {
        func children(of node: Node) -> [Node] { node.children }
        func frame(of node: Node, in root: Node) -> CGRect { node.frame }
        func isHidden(_ node: Node) -> Bool { node.hidden }
        func isContainer(_ node: Node) -> Bool { true }
        func clips(_ node: Node) -> Bool { node.clips }
        func draws(_ node: Node) -> Bool { node.draws }
        func isDescendant(_ node: Node, of ancestor: Node) -> Bool {
            ancestor.children.contains { $0 === node || isDescendant(node, of: $0) }
        }
    }

    func testOnlyVisiblePredecessorsCanObstructAMember() {
        let tree = Tree(), root = Node(), target = Node(), paint = Node(), host = Node()
        paint.draws = true
        host.children = [paint]
        root.children = [host, target, paint]
        func blocked(hosts: Set<ObjectIdentifier> = [], members: Set<ObjectIdentifier> = []) -> Bool {
            tree.occluded(target, frame: target.frame, in: root, hosts: hosts, members: members)
        }
        XCTAssertTrue(blocked())
        XCTAssertFalse(blocked(hosts: [ObjectIdentifier(host)]))
        XCTAssertFalse(blocked(members: [ObjectIdentifier(paint)]))
        paint.hidden = true
        XCTAssertFalse(blocked())
        paint.hidden = false
        host.frame.origin.x = 100
        host.clips = true
        XCTAssertFalse(blocked())
        root.children = [host]
        XCTAssertTrue(blocked())
        host.children = [target]
        XCTAssertFalse(blocked())
    }
}

final class GlassLensMotionTests: XCTestCase {
    func testShortTapTravelsBeforeDroppingAndReusesRestingFrame() {
        var motion = GlassLensMotion()
        let rest = CGRect(x: 0, y: 0, width: 42, height: 28)
        let next = rest.offsetBy(dx: 42, dy: 0)
        XCTAssertNil(motion.frame(.zero, lifted: false))
        XCTAssertEqual(motion.frame(rest, lifted: false), rest)
        func update(_ lifted: Bool, at time: Double, travelling: Bool = false, dropping: Bool = false) -> GlassLensMotion.Step {
            motion.update(selection: next, lifted: lifted, direct: false, travelling: travelling, dropping: dropping,
                          transition: .immediate, now: time)
        }
        XCTAssertEqual(update(true, at: 0), .grow(rest))
        XCTAssertEqual(motion.frame(next, lifted: true), CGRect(x: 32, y: -8, width: 62, height: 44))
        XCTAssertEqual(update(true, at: 0.05, travelling: true), .wait)
        XCTAssertEqual(update(false, at: 0.1), .hold(GlassLensMotion.minimumLift - 0.1))
        XCTAssertEqual(update(false, at: 0.2, dropping: true), .wait)
        XCTAssertEqual(update(true, at: 0.3, dropping: true), .move)
        XCTAssertEqual(update(false, at: 0.36), .release(.spring(0.45)))
        XCTAssertFalse(motion.isLifted)
    }

    func testDirectRenderingNeverWaitsForLiftOrDrop() {
        var motion = GlassLensMotion()
        for lifted in [true, false] {
            let step = motion.update(selection: nil, lifted: lifted, direct: true, travelling: true, dropping: true,
                                     transition: .immediate, now: 1)
            XCTAssertEqual(step, .direct(lifted))
            XCTAssertEqual(motion.isLifted, lifted)
        }
    }
}
