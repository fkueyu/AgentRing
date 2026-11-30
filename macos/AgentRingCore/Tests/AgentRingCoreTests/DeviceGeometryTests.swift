import XCTest
@testable import AgentRingCore

final class DeviceGeometryTests: XCTestCase {
    private func singleAgent(ts: Double = 1_900) -> RingSnapshot {
        let agent = RingAgentSnapshot(
            key: "dsh:0",
            source: "dsh",
            sessionId: "0",
            label: "project",
            state: .thinking,
            sinceMs: 0,
            updatedMs: 0
        )
        return RingSnapshot(ts: ts, active: 1, agents: [agent])
    }

    func testHelloLineParsing() {
        let geometry = DeviceGeometry(helloLine: "AGENTRING hello 1 pixels=60 shape=strip")
        XCTAssertEqual(geometry?.pixels, 60)
        XCTAssertEqual(geometry?.topology, .strip)

        XCTAssertNil(DeviceGeometry(helloLine: "hello"))
        XCTAssertNil(DeviceGeometry(helloLine: "AGENTRING hello 1 shape=ring"))
        XCTAssertNil(DeviceGeometry(helloLine: "AGENTRING hello 1 pixels=12"))
    }

    func testGeometryClampsToSupportedRange() {
        XCTAssertEqual(DeviceGeometry(pixels: 0, topology: .strip).pixels, 1)
        XCTAssertEqual(DeviceGeometry(pixels: 5_000, topology: .ring).pixels, 300)
        XCTAssertEqual(DeviceGeometry.fallback.pixels, 24)
        XCTAssertEqual(DeviceGeometry.fallback.topology, .ring)
    }

    func testFrameLengthFollowsPixelCount() {
        var config = RingConfig.fallback
        config.display.currentLimitMa = 5_000
        for pixels in [8, 24, 60] {
            for topology in [LedTopology.ring, .strip] {
                let frame = FrameRenderer.render(
                    singleAgent(),
                    config: config,
                    leds: pixels,
                    topology: topology
                )
                XCTAssertEqual(frame.count, pixels * 3, "\(pixels) \(topology)")
            }
        }
    }

    /// A comet wraps on a ring; on a strip it bounces, so pixel 0 stays dark
    /// while the head sweeps the far end.
    func testCometDoesNotWrapOnAStrip() {
        var config = RingConfig.fallback
        config.display.brightness = 1
        config.display.gamma = 1
        config.display.currentLimitMa = 5_000
        config.motion.effects.thinking = "comet"
        config.motion.speeds.thinking = 1

        let ring = FrameRenderer.render(
            singleAgent(),
            config: config,
            leds: 10,
            topology: .ring
        )
        let strip = FrameRenderer.render(
            singleAgent(),
            config: config,
            leds: 10,
            topology: .strip
        )

        let ringGlow = Int(ring[0]) + Int(ring[1]) + Int(ring[2])
        let stripGlow = Int(strip[0]) + Int(strip[1]) + Int(strip[2])
        XCTAssertGreaterThan(ringGlow, 200, "ring comet wraps onto pixel 0")
        XCTAssertLessThan(stripGlow, 40, "strip comet bounces and leaves pixel 0 dark")
    }
}
