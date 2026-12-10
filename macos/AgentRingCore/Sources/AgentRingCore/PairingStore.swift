import Foundation

/// One ring the Mac has authorised. Persisted in `rings.json`; the secret is
/// the only proof of authorisation (see ADR-011 / `docs/pairing.zh.md`).
public struct RingRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var secret: String
    public var pixels: Int
    public var shape: String
    public var lastIp: String?
    public var pairedAt: String?
    public var lastSeen: String?

    public init(
        id: String,
        name: String,
        secret: String,
        pixels: Int = DeviceGeometry.fallback.pixels,
        shape: String = DeviceGeometry.fallback.topology.rawValue,
        lastIp: String? = nil,
        pairedAt: String? = nil,
        lastSeen: String? = nil
    ) {
        self.id = id.lowercased()
        self.name = name
        self.secret = secret.lowercased()
        self.pixels = pixels
        self.shape = shape
        self.lastIp = lastIp
        self.pairedAt = pairedAt
        self.lastSeen = lastSeen
    }

    public var topology: LedTopology { LedTopology(rawValue: shape) ?? .ring }
    public var geometry: DeviceGeometry { DeviceGeometry(pixels: pixels, topology: topology) }
}

/// A ring removed in the app while it was offline. The Mac answers its hellos
/// with `revoke` until `until`, so the ring clears the stale pairing by itself.
public struct RevokedRing: Codable, Sendable, Equatable {
    public var id: String
    public var until: String

    public init(id: String, until: String) {
        self.id = id.lowercased()
        self.until = until
    }
}

public struct RingStoreFile: Codable, Sendable, Equatable {
    public var version: Int
    public var rings: [RingRecord]
    public var revoked: [RevokedRing]

    public init(version: Int = 1, rings: [RingRecord] = [], revoked: [RevokedRing] = []) {
        self.version = version
        self.rings = rings
        self.revoked = revoked
    }
}

/// Thread-safe owner of `rings.json`. The frame server calls it from its own
/// network queue while SwiftUI reads it through the service actor, so every
/// access goes through one lock and writes are atomic.
public final class PairingStore: @unchecked Sendable {
    public static let revokedRetention: TimeInterval = 7 * 24 * 60 * 60
    /// Persist `lastSeen` at most this often to keep the disk quiet.
    public static let markSeenWriteInterval: TimeInterval = 10

    public let url: URL
    private let lock = NSLock()
    private var file: RingStoreFile
    private var lastMarkSeenWrite: [String: Date] = [:]

    public init(fileURL: URL) {
        self.url = fileURL
        if
            let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode(RingStoreFile.self, from: data)
        {
            self.file = decoded
        } else {
            self.file = RingStoreFile()
        }
    }

    // MARK: - Reads

    public func allRings() -> [RingRecord] {
        lock.lock()
        defer { lock.unlock() }
        return file.rings
    }

    public func ring(id: String) -> RingRecord? {
        lock.lock()
        defer { lock.unlock() }
        return ringLocked(id)
    }

    public func hasRing(id: String) -> Bool {
        ring(id: id) != nil
    }

    public func verify(id: String, secret: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let record = ringLocked(id) else { return false }
        return record.secret == secret.lowercased()
    }

    /// Find the record that owns `secret`, whatever id it was stored under.
    /// A ring that comes back with a different id (firmware changed how the id
    /// is derived) is still the same authorised ring, because the secret is the
    /// authorisation and the id is only a routing hint.
    public func ring(matchingSecret secret: String) -> RingRecord? {
        lock.lock()
        defer { lock.unlock() }
        let key = secret.lowercased()
        return file.rings.first { $0.secret == key }
    }

    /// Revoked ids are still rejected after removal; expired entries are
    /// treated as gone (and purged on the next write).
    public func isRevoked(id: String, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let key = id.lowercased()
        return file.revoked.contains { entry in
            guard entry.id == key else { return false }
            return (Self.date(entry.until) ?? .distantFuture) > now
        }
    }

    // MARK: - Writes

    @discardableResult
    public func upsert(_ record: RingRecord) throws -> RingRecord {
        lock.lock()
        defer { lock.unlock() }
        var clean = record
        clean.id = clean.id.lowercased()
        clean.secret = clean.secret.lowercased()
        let now = Self.timestamp(Date())
        if clean.pairedAt == nil { clean.pairedAt = now }
        clean.lastSeen = now
        if let index = file.rings.firstIndex(where: { $0.id == clean.id }) {
            file.rings[index] = clean
        } else {
            file.rings.append(clean)
        }
        file.revoked.removeAll { $0.id == clean.id }
        try saveLocked()
        return clean
    }

    /// Move an existing record to a new id, keeping its name and `pairedAt`.
    /// Returns the moved record, or nil when `id` is unknown. If `newID` is
    /// already taken, the moved record wins (the secret proved it is the real
    /// owner of that slot).
    @discardableResult
    public func rekey(id: String, to newID: String, now: Date = Date()) throws -> RingRecord? {
        lock.lock()
        defer { lock.unlock() }
        let oldKey = id.lowercased()
        let newKey = newID.lowercased()
        guard oldKey != newKey,
              let index = file.rings.firstIndex(where: { $0.id == oldKey })
        else { return nil }
        var record = file.rings.remove(at: index)
        file.rings.removeAll { $0.id == newKey }
        record.id = newKey
        record.lastSeen = Self.timestamp(now)
        file.rings.append(record)
        file.revoked.removeAll { $0.id == newKey }
        lastMarkSeenWrite[oldKey] = nil
        try saveLocked()
        return record
    }

    public func remove(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let key = id.lowercased()
        file.rings.removeAll { $0.id == key }
        lastMarkSeenWrite[key] = nil
        try saveLocked()
    }

    public func rename(id: String, name: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let index = file.rings.firstIndex(where: { $0.id == id.lowercased() }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        file.rings[index].name = String(trimmed.prefix(60))
        try saveLocked()
    }

    /// Refresh the cached geometry/address after a paired hello. `lastSeen` is
    /// persisted at most every 10 seconds; a geometry or address change writes
    /// immediately because the UI depends on it.
    public func markSeen(
        id: String,
        ip: String? = nil,
        pixels: Int? = nil,
        shape: String? = nil,
        now: Date = Date()
    ) {
        lock.lock()
        defer { lock.unlock() }
        let key = id.lowercased()
        guard let index = file.rings.firstIndex(where: { $0.id == key }) else { return }
        var changed = false
        if let ip, file.rings[index].lastIp != ip {
            file.rings[index].lastIp = ip
            changed = true
        }
        if let pixels, file.rings[index].pixels != pixels {
            file.rings[index].pixels = pixels
            changed = true
        }
        if let shape, file.rings[index].shape != shape {
            file.rings[index].shape = shape
            changed = true
        }
        file.rings[index].lastSeen = Self.timestamp(now)

        let lastWrite = lastMarkSeenWrite[key] ?? .distantPast
        if changed || now.timeIntervalSince(lastWrite) >= Self.markSeenWriteInterval {
            lastMarkSeenWrite[key] = now
            try? saveLocked()
        }
    }

    /// Remember that a ring was removed while offline. The frame server answers
    /// its next hello with `revoke` so it drops the stale pairing.
    public func addRevoked(
        id: String,
        now: Date = Date(),
        retention: TimeInterval = PairingStore.revokedRetention
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        let key = id.lowercased()
        file.revoked.removeAll { $0.id == key }
        file.revoked.append(RevokedRing(id: key, until: Self.timestamp(now.addingTimeInterval(retention))))
        if file.revoked.count > 64 {
            file.revoked.removeFirst(file.revoked.count - 64)
        }
        try saveLocked()
    }

    public func purgeExpiredRevoked(now: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }
        let before = file.revoked.count
        file.revoked.removeAll { entry in
            (Self.date(entry.until) ?? .distantPast) <= now
        }
        guard file.revoked.count != before else { return }
        try saveLocked()
    }

    // MARK: - Internals

    private func ringLocked(_ id: String) -> RingRecord? {
        let key = id.lowercased()
        return file.rings.first { $0.id == key }
    }

    private func saveLocked() throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(file)
        try data.write(to: url, options: .atomic)
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func date(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

/// A stable Mac identity, generated once and kept in `identity.json`. The ring
/// stores this value as its owner; if the file is lost the Mac looks like a
/// different host and every ring must be paired again.
public enum HostIdentity {
    public static let fileName = "identity.json"

    public static func loadOrCreate(at fileURL: URL) throws -> String {
        if
            let data = try? Data(contentsOf: fileURL),
            let stored = try? JSONDecoder().decode(IdentityFile.self, from: data),
            UUID(uuidString: stored.hostId) != nil
        {
            return stored.hostId.lowercased()
        }
        let identity = UUID().uuidString.lowercased()
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(IdentityFile(hostId: identity)).write(to: fileURL, options: .atomic)
        return identity
    }

    private struct IdentityFile: Codable {
        var version = 1
        var hostId: String
    }
}
