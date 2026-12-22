import Foundation
import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class GlassPlacementTests: XCTestCase {
    private struct Animation: GlassAnimationSource {
        var beginTime = 0.0
        var timeOffset = 0.0
        var installed: TimeInterval?
        var childOffset = 0.0
        var playsOnce = true
        var spring: (mass: CGFloat, stiffness: CGFloat)?
        var duration = 2.0
        var curve = GlassTimingCurve(0, 0, 1, 1)
        func localTime(_ time: TimeInterval) -> TimeInterval { time - 10 }
    }

    private struct Sample: GlassGeometrySample {
        var point = CGPoint.zero
        var size = CGSize.zero
        var rect = CGRect.zero
        var scalar: CGFloat?
    }

    func testGroupedTimingUsesLocalClockAndRejectsReplacedAnimation() throws {
        let source = Animation(timeOffset: 0.25, installed: 21, childOffset: 0.75)
        let held = try XCTUnwrap(LoomGlassPlacementMotion(source, now: 22, justInstalled: false))
        XCTAssertEqual(held.start, 21.5)
        XCTAssertEqual(held.remaining(at: 22)?.duration, 1.5)
        XCTAssertTrue(held.matches(installation: 21, beginTime: 10))
        XCTAssertFalse(held.matches(installation: 22, beginTime: 0))
        let fresh = try XCTUnwrap(LoomGlassPlacementMotion(source, now: 22, justInstalled: true))
        XCTAssertEqual(fresh.start, 22.5)
        XCTAssertEqual(fresh.remaining(at: 22)?.curve, source.curve)
        XCTAssertNil(fresh.remaining(at: 24.5))
    }

    func testExplicitStartAndInterruptedBezier() throws {
        let source = Animation(beginTime: 20, curve: GlassTimingCurve(0.25, 0, 0.75, 1))
        let motion = try XCTUnwrap(LoomGlassPlacementMotion(source, now: 31, justInstalled: false))
        XCTAssertEqual(motion.start, 30)
        XCTAssertTrue(motion.matches(installation: nil, beginTime: 20))
        XCTAssertFalse(motion.matches(installation: nil, beginTime: 21))
        let remaining = try XCTUnwrap(motion.remaining(at: 31))
        XCTAssertEqual(remaining.duration, 1)
        XCTAssertEqual(remaining.curve.p1.x, 0.375, accuracy: 0.000001)
        XCTAssertEqual(remaining.curve.p1.y, 0.5, accuracy: 0.000001)
        XCTAssertEqual(remaining.curve.p2.x, 0.75, accuracy: 0.000001)
        XCTAssertEqual(remaining.curve.p2.y, 1, accuracy: 0.000001)
    }

    func testSpringAndRejectedTimings() throws {
        let spring = try XCTUnwrap(LoomGlassPlacementMotion(Animation(spring: (1, 4)), now: 20, justInstalled: true))
        XCTAssertEqual(spring.duration, .pi, accuracy: 0.000001)
        XCTAssertEqual(spring.timing, GlassTimingCurve(0.5, 1.133, 1, 1))
        for invalid in [Animation(beginTime: 1), Animation(playsOnce: false), Animation(spring: (1, 0)),
                        Animation(duration: .infinity), Animation(duration: 0), Animation(timeOffset: .nan)] {
            XCTAssertNil(LoomGlassPlacementMotion(invalid, now: 20, justInstalled: false))
        }
    }

    func testMemberResizesButAncestorScrollOnlyMovesFrame() {
        let model = LoomGlassPlacementGeometry(position: CGPoint(x: 50, y: 60), bounds: CGRect(x: 1, y: 2, width: 40, height: 20),
                                               anchor: CGPoint(x: 0.25, y: 0.5))
        var sampled = model
        sampled.sample("bounds.size", from: Sample(size: CGSize(width: 60, height: 12)), presentation: nil)
        sampled.sample("position.x", from: Sample(scalar: 58), presentation: nil)
        sampled.sample("bounds.origin", from: Sample(point: CGPoint(x: 11, y: 6)), presentation: nil)
        sampled.sample("position.y", from: Optional<Sample>.none, presentation: model)
        XCTAssertEqual(sampled.origin, CGPoint(x: 43, y: 54))
        var member = CGRect(x: 5, y: 6, width: 40, height: 20)
        var ancestor = member
        sampled.adjust(&member, relativeTo: model, member: true)
        sampled.adjust(&ancestor, relativeTo: model, member: false)
        XCTAssertEqual(member, CGRect(x: 8, y: 10, width: 60, height: 12))
        XCTAssertEqual(ancestor, CGRect(x: -2, y: 6, width: 40, height: 20))
    }
}
