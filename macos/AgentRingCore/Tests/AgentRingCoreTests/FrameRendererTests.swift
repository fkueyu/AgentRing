import XCTest
@testable import AgentRingCore

final class FrameRendererTests: XCTestCase {
    private func snapshot(
        _ states: [RingState],
        source: String = "dsh",
        sinceMs: Double = 0
    ) -> RingSnapshot {
        let agents = states.enumerated().map { index, state in
            RingAgentSnapshot(
                key: "\(source):\(index)",
                source: source,
                sessionId: "\(index)",
                label: "project\(index)",
                state: state,
                sinceMs: sinceMs,
                updatedMs: 0
            )
        }
        return RingSnapshot(
            ts: 0,
            active: states.filter { $0 != .idle }.count,
            agents: agents
        )
    }

    private func litIndices(_ frame: [UInt8]) -> [Int] {
        (0..<(frame.count / 3)).filter { index in
            frame[index * 3] + frame[index * 3 + 1] + frame[index * 3 + 2] > 0
        }
    }

    func testFrameIsTwentyFourRGBTriples() {
        var config = RingConfig.fallback
        config.display.currentLimitMa = 2000
        let frame = FrameRenderer.render(snapshot([.thinking]), config: config)
        XCTAssertEqual(frame.count, 72)
    }

    func testSplitDistributesTheRemainder() {
        var config = RingConfig.fallback
        config.layout.maxAgents = 5
        config.layout.gapLeds = 1
        config.display.brightness = 1
        config.display.currentLimitMa = 2000
        let frame = FrameRenderer.render(
            snapshot(Array(repeating: .thinking, count: 5)),
            config: config
        )
        let runs = litIndices(frame).reduce(into: [Int]()) { runs, index in
            if index == 0 || !litIndices(frame).contains(index - 1) {
                runs.append(1)
            } else {
                runs[runs.count - 1] += 1
            }
        }
        XCTAssertEqual(runs, [4, 4, 4, 4, 3])
    }

    func testWaitingAlwaysUsesTheReminderColour() {
        var config = RingConfig.fallback
        config.display.accent = "rainbow"
        config.display.brightness = 1
        config.display.gamma = 1
        config.display.currentLimitMa = 2000
        var effects = config.motion.effects
        effects.waiting = "blink"
        config.motion.effects = effects
        let frame = FrameRenderer.render(snapshot([.waiting]), config: config)
        XCTAssertEqual(Array(frame[0..<3]), [255, 170, 40])
    }

    func testDoneUsesTheDoneColour() {
        var config = RingConfig.fallback
        config.display.accent = "rainbow"
        config.display.brightness = 1
        config.display.gamma = 1
        config.display.currentLimitMa = 2000
        var effects = config.motion.effects
        effects.done = "solid"
        config.motion.effects = effects
        let frame = FrameRenderer.render(snapshot([.done]), config: config)
        XCTAssertEqual(Array(frame[0..<3]), [24, 132, 66])
    }

    func testSourceColourReachesTheLEDs() {
        var config = RingConfig.fallback
        config.display.accent = "source"
        config.display.brightness = 1
        config.display.gamma = 1
        config.display.currentLimitMa = 2000
        var source = config.sources["dsh"] ?? RingConfig.Source()
        source.color = "#4d6bfe"
        config.sources["dsh"] = source
        var effects = config.motion.effects
        effects.tool = "comet"
        config.motion.effects = effects
        let frame = FrameRenderer.render(snapshot([.tool]), config: config)
        XCTAssertEqual(Array(frame[0..<3]), [77, 107, 254])
    }

    func testDisabledSourceFallsBackToStandby() {
        var config = RingConfig.fallback
        config.sources["dsh"] = RingConfig.Source(enabled: false, color: "#4d6bfe")
        config.display.standby = "dot"
        let frame = FrameRenderer.render(snapshot([.thinking]), config: config)
        XCTAssertEqual(litIndices(frame).count, 1)
    }

    func testStandbyDotLightsOneLED() {
        var config = RingConfig.fallback
        config.display.standby = "dot"
        config.display.brightness = 1
        config.display.standbyColor = "#b4beff"
        let frame = FrameRenderer.render(snapshot([]), config: config)
        XCTAssertEqual(litIndices(frame), [0])
        XCTAssertEqual(Array(frame[0..<3]), [22, 23, 31])
    }

    func testPowerBudgetScalesTheWholeFrame() {
        var config = RingConfig.fallback
        config.display.brightness = 1
        config.display.gamma = 1
        config.display.currentLimitMa = 300
        config.stateColors["done"] = "#ffffff"
        var effects = config.motion.effects
        effects.done = "solid"
        config.motion.effects = effects
        let frame = FrameRenderer.render(snapshot([.done]), config: config)
        let estimated = frame.reduce(0) { $0 + Int($1) } / 20
        XCTAssertLessThanOrEqual(estimated, 301)
    }

    func testNightModeLowersTheFrame() {
        var day = RingConfig.fallback
        day.display.brightness = 0.5
        day.display.gamma = 1
        day.display.currentLimitMa = 2000
        var effects = day.motion.effects
        effects.done = "solid"
        day.motion.effects = effects
        day.stateColors["done"] = "#ffffff"

        var night = day
        night.display.nightMode.enabled = true
        night.display.nightMode.startMinute = 0
        night.display.nightMode.endMinute = 1439
        night.display.nightMode.brightness = 0.1
        let now = 1_700_000_000_000.0
        let dayFrame = FrameRenderer.render(snapshot([.done]), config: day, now: now)
        let nightFrame = FrameRenderer.render(snapshot([.done]), config: night, now: now)
        XCTAssertLessThan(nightFrame.max() ?? 0, dayFrame.max() ?? 0)
    }
}
