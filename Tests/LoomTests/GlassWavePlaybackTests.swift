import Foundation
import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class GlassWavePlaybackTests: XCTestCase {
    func testSeededWavesAndStepClamping() throws {
        var a = GlassWavePlayback()
        var b = GlassWavePlayback()
        let spec = LoomGlassWaveSpec(.record(["seed": .int(42), "crests": .int(2)]))
        XCTAssertTrue(a.configure(spec, dark: false, level: 0.75))
        XCTAssertFalse(a.configure(spec, dark: false, level: 0.75))
        XCTAssertTrue(b.configure(spec, dark: false, level: 0.75))
        XCTAssertTrue(a.animates(reducedMotion: false, active: true))
        XCTAssertFalse(a.animates(reducedMotion: true, active: true))
        XCTAssertFalse(a.animates(reducedMotion: false, active: false))
        XCTAssertFalse(a.step(6, animates: true))
        XCTAssertFalse(b.step(0.05, animates: true))
        let first = try XCTUnwrap(a.model)
        let second = try XCTUnwrap(b.model)
        XCTAssertEqual(first.parameters(width: 90, spec: spec), second.parameters(width: 90, spec: spec))
        XCTAssertEqual(first.target, 0.5, accuracy: 0.000001)
    }

    func testFlatModeAndPausedColorTransition() {
        var playback = GlassWavePlayback()
        let spec = LoomGlassWaveSpec(.record(["flat": .bool(true)]))
        XCTAssertTrue(playback.configure(spec, dark: true, level: 0))
        XCTAssertEqual(playback.mode(hasBackdrop: true), .flat)
        XCTAssertFalse(playback.animates(reducedMotion: false, active: true))
        playback.recolor(from: [0, 1], animated: true)
        for _ in 0..<3 { XCTAssertFalse(playback.step(0.05, animates: false)) }
        XCTAssertEqual(playback.colors(toward: [1, 0]), [0.5, 0.5])
        XCTAssertEqual(playback.colors(toward: [1]), [1])
        for _ in 0..<2 { XCTAssertFalse(playback.step(0.05, animates: false)) }
        XCTAssertTrue(playback.step(0.05, animates: false))
        XCTAssertNil(playback.fade)
        XCTAssertEqual(playback.colors(toward: [1, 0]), [1, 0])
    }

    func testAtlasSeparatesAllFramesAndPreservesSizes() {
        let sizes = [(width: 180, height: 60), (width: 80, height: 10), (width: 80, height: 10)]
        let atlas = GlassWaveAtlasLayout.layout(sizes)
        XCTAssertEqual(atlas.slots.count, 3)
        var occupied: [CGRect] = []
        for frame in atlas.slots {
            XCTAssertEqual(frame.count, sizes.count)
            for (slot, size) in zip(frame, sizes) {
                XCTAssertEqual(slot.width, size.width)
                XCTAssertEqual(slot.height, size.height)
                let rect = CGRect(x: slot.x, y: slot.y, width: slot.width, height: slot.height)
                XCTAssertTrue(CGRect(x: 0, y: 0, width: atlas.width, height: atlas.height).contains(rect))
                XCTAssertFalse(occupied.contains { $0.intersects(rect) })
                occupied.append(rect)
            }
        }
    }
}
