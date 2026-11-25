import XCTest
@testable import AgentRingCore

final class DemoDirectorTests: XCTestCase {
    func testDemoHasThreeActiveSessions() {
        let agents = DemoDirector.agents(elapsedMs: 0)
        XCTAssertEqual(agents.count, 3)
        XCTAssertEqual(agents.map(\.label), ["AgentRing", "Codex", "Claude Code"])
        XCTAssertEqual(agents.map(\.source), ["dsh", "codex", "claude"])
        XCTAssertTrue(agents.allSatisfy { $0.state != .idle })
        XCTAssertEqual(DemoDirector.activeCount(elapsedMs: 0), 3)
    }

    func testDemoStatesRotate() {
        let first = DemoDirector.agents(elapsedMs: 0).map(\.state)
        let second = DemoDirector.agents(elapsedMs: 4_100).map(\.state)
        let third = DemoDirector.agents(elapsedMs: 8_100).map(\.state)
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(second, third)
    }

    func testDemoToolNamesMatchState() {
        let agents = DemoDirector.agents(elapsedMs: 0)
        for agent in agents {
            switch agent.state {
            case .tool: XCTAssertEqual(agent.tool, "bash")
            case .editing: XCTAssertEqual(agent.tool, "apply_patch")
            default: XCTAssertNil(agent.tool)
            }
        }
    }
}
