import Foundation

/// The versioned firmware descriptor published under
/// `https://ainx.ink/agentring/firmware/manifest.json`.
public struct FirmwareManifest: Codable, Sendable, Equatable {
    public struct Image: Codable, Sendable, Equatable {
        public let file: String
        public let offset: UInt32
        public let size: Int
        public let sha256: String

        public init(file: String, offset: UInt32, size: Int, sha256: String) {
            self.file = file
            self.offset = offset
            self.size = size
            self.sha256 = sha256
        }
    }

    public let schema: Int
    public let version: String
    public let builtAt: String
    public let fqbn: String
    public let partitionScheme: String
    public let app: Image
    public let merged: Image
    public let notes: String?

    public init(
        schema: Int,
        version: String,
        builtAt: String,
        fqbn: String,
        partitionScheme: String,
        app: Image,
        merged: Image,
        notes: String? = nil
    ) {
        self.schema = schema
        self.version = version
        self.builtAt = builtAt
        self.fqbn = fqbn
        self.partitionScheme = partitionScheme
        self.app = app
        self.merged = merged
        self.notes = notes
    }
}
