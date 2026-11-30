import Foundation

/// A ring bound to this Mac, as reported by the service's `/rings` endpoint.
public struct RingStatus: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var pixels: Int
    public var shape: String
    public var connected: Bool
    public var ip: String?
    public var lastFrameAt: Double
    public var lastSeen: String?
    public var legacy: Bool

    public init(
        id: String,
        name: String,
        pixels: Int,
        shape: String,
        connected: Bool,
        ip: String?,
        lastFrameAt: Double,
        lastSeen: String?,
        legacy: Bool
    ) {
        self.id = id
        self.name = name
        self.pixels = pixels
        self.shape = shape
        self.connected = connected
        self.ip = ip
        self.lastFrameAt = lastFrameAt
        self.lastSeen = lastSeen
        self.legacy = legacy
    }

    public var geometry: DeviceGeometry {
        DeviceGeometry(pixels: pixels, topology: LedTopology(rawValue: shape) ?? .ring)
    }
}

/// A nearby ring that knocked while the pairing window was open.
public struct PairingCandidate: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var pixels: Int
    public var shape: String
    public var ip: String
    public var firmware: String?
    public var connectedAt: String?

    public init(
        id: String,
        pixels: Int,
        shape: String,
        ip: String,
        firmware: String?,
        connectedAt: String?
    ) {
        self.id = id
        self.pixels = pixels
        self.shape = shape
        self.ip = ip
        self.firmware = firmware
        self.connectedAt = connectedAt
    }
}

public enum CoreISO8601 {
    /// `ISO8601DateFormatter` is not `Sendable`; make one per call (cheap and
    /// only used on connection events).
    public static func string(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
