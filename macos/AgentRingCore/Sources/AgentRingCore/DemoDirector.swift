import Foundation

/// Deterministic synthetic sessions for App Store review and demos.
///
/// The app can show a populated Preview/Lighting page without any agent or
/// physical ring. The states rotate so the menu-bar attention badges, the
/// legend and the ring animation all have something to show.
public enum DemoDirector {
    public static let sessionCount = 3

    private struct Persona {
        let source: String
        let session: String
        let label: String
        let cwd: String
        let states: [RingState]
    }

    private static let personas: [Persona] = [
        Persona(
            source: "dsh",
            session: "demo-dsh",
            label: "AgentRing",
            cwd: "/Users/demo/Project/AINX/AgentRing",
            states: [.thinking, .tool, .editing, .waiting]
        ),
        Persona(
            source: "codex",
            session: "demo-codex",
            label: "Codex",
            cwd: "/Users/demo/Project/ledger",
            states: [.tool, .editing, .waiting, .thinking]
        ),
        Persona(
            source: "claude",
            session: "demo-claude",
            label: "Claude Code",
            cwd: "/Users/demo/Project/website",
            states: [.editing, .waiting, .thinking, .tool]
        ),
    ]

    /// `elapsedMs` is time since demo mode was enabled. The phase changes every
    /// four seconds so the demo has visible motion without being frantic.
    public static func agents(elapsedMs: Double) -> [RingAgentSnapshot] {
        let phase = Int(Swift.max(0, elapsedMs) / 4_000) % personas.count
        let since = elapsedMs.truncatingRemainder(dividingBy: 4_000)

        return personas.enumerated().map { index, persona in
            let state = persona.states[phase % persona.states.count]
            return RingAgentSnapshot(
                key: "\(persona.source):\(persona.session)",
                source: persona.source,
                sessionId: persona.session,
                label: persona.label,
                cwd: persona.cwd,
                tool: toolName(for: state),
                state: state,
                sinceMs: since,
                updatedMs: 0
            )
        }
    }

    public static func activeCount(elapsedMs: Double) -> Int {
        agents(elapsedMs: elapsedMs).filter { $0.state != .idle }.count
    }

    private static func toolName(for state: RingState) -> String? {
        switch state {
        case .tool: "bash"
        case .editing: "apply_patch"
        default: nil
        }
    }
}
