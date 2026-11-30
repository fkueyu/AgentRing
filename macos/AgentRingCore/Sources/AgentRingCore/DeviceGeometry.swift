// DeviceGeometry.swift — how many LEDs the ring/strip has and how they are laid out.
//
// The ring reports its geometry in the stream hello line. Everything that
// renders (frame bytes, the in-app preview, power estimates) reads this type, so
// the preview and the hardware cannot disagree about the shape or the count.

public enum LedTopology: String, Codable, Sendable, CaseIterable {
    case ring
    case strip

    public var isRing: Bool { self == .ring }
    public var isStrip: Bool { self == .strip }
}

public struct DeviceGeometry: Codable, Sendable, Equatable {
    public static let maxPixels = 300
    public static let minPixels = 1

    public static let fallback = DeviceGeometry(pixels: 24, topology: .ring)

    public let pixels: Int
    public let topology: LedTopology

    public init(pixels: Int, topology: LedTopology) {
        self.pixels = Swift.min(Swift.max(DeviceGeometry.minPixels, pixels), DeviceGeometry.maxPixels)
        self.topology = topology
    }

    /// Compact round-trip form used for persistence and dev overrides:
    /// `24ring`, `60strip`.
    public init?(compact: String) {
        let raw = compact.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digits = raw.prefix { $0.isNumber }
        guard let pixels = Int(digits) else { return nil }
        if raw.hasSuffix("strip") {
            self.init(pixels: pixels, topology: .strip)
        } else if raw.hasSuffix("ring") {
            self.init(pixels: pixels, topology: .ring)
        } else {
            return nil
        }
    }

    public var compact: String { "\(pixels)\(topology.rawValue)" }

    /// Parse the payload the ring writes on connect:
    /// `AGENTRING hello 1 pixels=24 shape=ring`.
    public init?(helloLine: String) {
        let trimmed = helloLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("AGENTRING hello") else { return nil }
        var pixels: Int?
        var topology: LedTopology?
        for token in trimmed.split(separator: " ").dropFirst(2) {
            let parts = token.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "pixels": pixels = Int(parts[1])
            case "shape": topology = LedTopology(rawValue: String(parts[1]))
            default: break
            }
        }
        guard let pixels, let topology else { return nil }
        self.init(pixels: pixels, topology: topology)
    }
}
