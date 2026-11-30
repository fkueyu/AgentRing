import Foundation

/// State a ring announces in its v2 hello. `legacy` is not sent on the wire —
/// it is what the server assigns to v1 hello lines.
public enum StreamHelloState: String, Sendable {
    case paired
    case unpaired
    case probe
    case legacy
}

/// One hello line exchanged at the start of the 7802 frame stream.
///
/// Version 1 is the legacy firmware and carries only `pixels` / `shape`; the
/// server never writes text back to a v1 client. Version 2 adds the ring id,
/// the pairing state and (for paired rings) the shared secret. See
/// `docs/pairing.zh.md` for the full state machine.
public struct StreamHello: Sendable, Equatable {
    /// Longest hello line we accept (bytes, including the newline).
    public static let maxLineBytes = 160
    public static let secretLength = 32

    public let version: Int
    public let ringID: String?
    public let secret: String?
    public let pixels: Int
    public let topology: LedTopology
    public let state: StreamHelloState
    public let firmware: String?

    public var isLegacy: Bool { version < 2 || state == .legacy }
    public var geometry: DeviceGeometry { DeviceGeometry(pixels: pixels, topology: topology) }

    public init(
        version: Int,
        ringID: String? = nil,
        secret: String? = nil,
        pixels: Int = DeviceGeometry.fallback.pixels,
        topology: LedTopology = DeviceGeometry.fallback.topology,
        state: StreamHelloState,
        firmware: String? = nil
    ) {
        self.version = version
        self.ringID = ringID?.lowercased()
        self.secret = secret?.lowercased()
        self.pixels = pixels
        self.topology = topology
        self.state = state
        self.firmware = firmware
    }

    /// Parse a hello line. Returns nil when the line is not a hello or when a
    /// v2 line is missing fields the server must act on (id/state/secret).
    /// A v1 line without geometry is still valid and falls back to 24/ring,
    /// matching the old `DeviceGeometry(helloLine:)` behavior.
    public init?(line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= Self.maxLineBytes else { return nil }
        let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard tokens.count >= 3, tokens[0] == "AGENTRING", tokens[1] == "hello" else { return nil }
        guard let version = Int(tokens[2]) else { return nil }

        var fields: [String: String] = [:]
        for token in tokens.dropFirst(3) {
            guard let equals = token.firstIndex(of: "=") else { continue }
            let key = String(token[..<equals]).lowercased()
            let value = String(token[token.index(after: equals)...])
            guard !key.isEmpty, !value.isEmpty else { continue }
            fields[key] = value
        }

        let pixels = fields["pixels"].flatMap(Int.init) ?? DeviceGeometry.fallback.pixels
        let topology = fields["shape"].flatMap(LedTopology.init(rawValue:)) ?? .ring
        let firmware = fields["fw"]

        if version <= 1 {
            self.init(
                version: version,
                pixels: pixels,
                topology: topology,
                state: .legacy,
                firmware: firmware
            )
            return
        }

        guard
            let rawState = fields["state"],
            let state = StreamHelloState(rawValue: rawState),
            state != .legacy,
            let rawID = fields["id"],
            let ringID = Self.normalizedRingID(rawID)
        else { return nil }

        let secret = fields["secret"]?.lowercased()
        if state == .paired {
            guard let secret, PairingSecret.isValid(secret) else { return nil }
        }

        self.init(
            version: version,
            ringID: ringID,
            secret: secret,
            pixels: pixels,
            topology: topology,
            state: state,
            firmware: firmware
        )
    }

    /// Build the wire line (used by tests and by firmware counterparts).
    public func line() -> String {
        var parts = ["AGENTRING", "hello", String(version)]
        if let ringID { parts.append("id=\(ringID)") }
        parts.append("pixels=\(pixels)")
        parts.append("shape=\(topology.rawValue)")
        if let firmware, !firmware.isEmpty { parts.append("fw=\(firmware)") }
        if version >= 2 {
            parts.append("state=\(state.rawValue)")
            if let secret { parts.append("secret=\(secret)") }
        }
        return parts.joined(separator: " ") + "\n"
    }

    /// Ring ids are the lower 32 bits of the MAC in hex; accept anything
    /// hex-looking so test rigs and future boards with longer ids still work.
    static func normalizedRingID(_ raw: String) -> String? {
        let value = raw.lowercased()
        guard (4...32).contains(value.count), value.allSatisfy(\.isHexDigit) else { return nil }
        return value
    }
}
