import Foundation

/// One validated SHA-addressed artwork item from the public sync mirror.
public struct SyncArtworkItem: Codable, Sendable, Equatable {
    public let songId: String
    public let raw: String
    public let sha256: String
    public let bytes: Int64
    public let contentType: String

    public init(
        songId: String, raw: String, sha256: String, bytes: Int64, contentType: String
    ) {
        self.songId = songId
        self.raw = raw
        self.sha256 = sha256
        self.bytes = bytes
        self.contentType = contentType
    }

    /// Validate all client-constructed URL and object-store inputs.
    public func validate() throws {
        guard !songId.isEmpty, songId.utf8.count <= 128,
              !raw.isEmpty, raw.utf8.count <= 4_096,
              Self.isValidSHA256(sha256),
              (1...8_388_608).contains(bytes),
              ["image/png", "image/jpeg", "image/webp"].contains(contentType) else {
            throw FestivalAPIError.invalidArtwork
        }
    }

    public static func isValidSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }
}

/// One version-routed public sync domain.
public struct SyncArtworkDomain: Decodable, Sendable {
    public let schemaVersion: Int
    public let status: Status
    public let totalCount: Int
    public let readyCount: Int
    public let reset: Bool
    public let items: [SyncArtworkItem]
    public let removed: [String]

    public enum Status: String, Decodable, Sendable {
        case ready
        case partial
        case unavailable
    }

    public init(
        schemaVersion: Int = 1, status: Status, totalCount: Int, readyCount: Int,
        reset: Bool, items: [SyncArtworkItem], removed: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.status = status
        self.totalCount = totalCount
        self.readyCount = readyCount
        self.reset = reset
        self.items = items
        self.removed = removed
    }

    public func validate() throws {
        guard schemaVersion == 1, (0...1_000_000).contains(totalCount),
              (0...totalCount).contains(readyCount),
              removed.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 }) else {
            throw FestivalAPIError.invalidResponse
        }
        try items.forEach { try $0.validate() }
    }
}

/// Exact public `/api/sync` wire envelope.
public struct SyncManifest: Decodable, Sendable {
    public let syncVersion: Int
    public let appVersion: String
    public let cursor: String
    public let domains: Domains

    public struct Domains: Decodable, Sendable {
        public let artwork: SyncArtworkDomain?
    }

    /// Validate version and every present domain before committing state.
    public func validate(expectedAppVersion: String) throws {
        guard syncVersion == 1, appVersion == expectedAppVersion,
              cursor.hasPrefix("s1.") else {
            throw FestivalAPIError.invalidResponse
        }
        try domains.artwork?.validate()
    }
}
