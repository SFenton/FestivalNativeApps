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
    public let position: String?

    public enum Status: String, Decodable, Sendable {
        case ready
        case partial
        case unavailable
    }

    public init(
        schemaVersion: Int = 1, status: Status, totalCount: Int, readyCount: Int,
        reset: Bool, items: [SyncArtworkItem], removed: [String], position: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.status = status
        self.totalCount = totalCount
        self.readyCount = readyCount
        self.reset = reset
        self.items = items
        self.removed = removed
        self.position = position
    }

    public func validate() throws {
        guard schemaVersion == 1, (0...1_000_000).contains(totalCount),
              (0...totalCount).contains(readyCount),
              removed.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 }) else {
            throw FestivalAPIError.invalidResponse
        }
        try items.forEach { try $0.validate() }
        if let position {
            _ = try SyncPosition(rawValue: position)
        }
    }
}

/// The service's monotonically increasing public sync position.
public struct SyncPosition: Codable, Sendable, Equatable, Hashable {
    public let epoch: String
    public let revision: UInt64

    public init(epoch: String, revision: UInt64) throws {
        guard !epoch.isEmpty, epoch.utf8.count <= 128,
              !epoch.contains(".") else {
            throw FestivalAPIError.invalidResponse
        }
        self.epoch = epoch
        self.revision = revision
    }

    public init(rawValue: String) throws {
        guard rawValue.utf8.count <= 160,
              let separator = rawValue.lastIndex(of: "."),
              separator != rawValue.startIndex,
              let revision = UInt64(rawValue[rawValue.index(after: separator)...]) else {
            throw FestivalAPIError.invalidResponse
        }
        try self.init(
            epoch: String(rawValue[..<separator]),
            revision: revision
        )
    }

    public var rawValue: String { "\(epoch).\(revision)" }

    public func isBehind(_ target: SyncPosition) -> Bool {
        epoch != target.epoch || revision < target.revision
    }
}

/// Availability of the optional public songs sync domain.
public enum SyncSongsStatus: String, Codable, Sendable {
    case ready
    case unavailable
}

/// One losslessly retained service-provided song object.
public struct SyncSongsItem: Codable, Sendable, Equatable {
    public let songId: String
    public let sha256: String
    public let songJSON: Data

    public init(songId: String, sha256: String, songJSON: Data) {
        self.songId = songId
        self.sha256 = sha256
        self.songJSON = songJSON
    }

    private enum CodingKeys: String, CodingKey {
        case songId, sha256, song, songJSON
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        songId = try container.decode(String.self, forKey: .songId)
        sha256 = try container.decode(String.self, forKey: .sha256)
        if let value = try? container.decode(LosslessJSON.self, forKey: .song) {
            songJSON = try JSONSerialization.data(
                withJSONObject: value.foundation,
                options: [.sortedKeys, .withoutEscapingSlashes]
            )
        } else {
            songJSON = try container.decode(Data.self, forKey: .songJSON)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(songId, forKey: .songId)
        try container.encode(sha256, forKey: .sha256)
        try container.encode(songJSON, forKey: .songJSON)
    }

    /// Validate the immutable server item and its existing `/api/songs` shape.
    public func validate() throws {
        guard !songId.isEmpty, songId.utf8.count <= 128,
              SyncArtworkItem.isValidSHA256(sha256) else {
            throw FestivalAPIError.invalidResponse
        }
        let song = try JSONDecoder().decode(Song.self, from: songJSON)
        guard song.songId == songId else {
            throw FestivalAPIError.invalidResponse
        }
    }
}

/// Incremental public Songs catalogue state from `/api/sync`.
public struct SyncSongsDomain: Decodable, Sendable, Equatable {
    public let schemaVersion: Int
    public let status: SyncSongsStatus
    public let position: String?
    public let publicationId: Int?
    public let currentSeason: Int?
    public let totalCount: Int
    public let manifestDigest: String
    public let reset: Bool
    public let items: [SyncSongsItem]
    public let removed: [String]

    public init(
        schemaVersion: Int = 1, status: SyncSongsStatus, position: String?,
        publicationId: Int?, currentSeason: Int?, totalCount: Int,
        manifestDigest: String, reset: Bool, items: [SyncSongsItem],
        removed: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.status = status
        self.position = position
        self.publicationId = publicationId
        self.currentSeason = currentSeason
        self.totalCount = totalCount
        self.manifestDigest = manifestDigest
        self.reset = reset
        self.items = items
        self.removed = removed
    }

    /// Validate one server domain before it can alter the durable snapshot.
    public func validate() throws {
        guard schemaVersion == 1,
              (0...1_000_000).contains(totalCount),
              items.count <= totalCount,
              removed.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 }),
              Set(items.map(\.songId)).count == items.count,
              Set(removed).count == removed.count else {
            throw FestivalAPIError.invalidResponse
        }
        switch status {
        case .ready:
            guard let position, publicationId.map({ $0 > 0 }) == true,
                  SyncArtworkItem.isValidSHA256(manifestDigest) else {
                throw FestivalAPIError.invalidResponse
            }
            _ = try SyncPosition(rawValue: position)
        case .unavailable:
            guard position == nil, publicationId == nil, currentSeason == nil,
                  totalCount == 0, manifestDigest.isEmpty, !reset,
                  items.isEmpty, removed.isEmpty else {
                throw FestivalAPIError.invalidResponse
            }
        }
        try items.forEach { try $0.validate() }
    }
}

private indirect enum LosslessJSON: Decodable {
    case object([String: LosslessJSON])
    case array([LosslessJSON])
    case string(String)
    case int64(Int64)
    case uint64(UInt64)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: DynamicJSONKey.self) {
            self = .object(try container.allKeys.reduce(into: [:]) { result, key in
                result[key.stringValue] = try container.decode(
                    LosslessJSON.self, forKey: key
                )
            })
        } else if var container = try? decoder.unkeyedContainer() {
            var values: [LosslessJSON] = []
            while !container.isAtEnd {
                values.append(try container.decode(LosslessJSON.self))
            }
            self = .array(values)
        } else {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int64.self) {
                self = .int64(value)
            } else if let value = try? container.decode(UInt64.self) {
                self = .uint64(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else {
                self = .number(try container.decode(Double.self))
            }
        }
    }

    var foundation: Any {
        switch self {
        case let .object(value): value.mapValues(\.foundation)
        case let .array(value): value.map(\.foundation)
        case let .string(value): value
        case let .int64(value): NSNumber(value: value)
        case let .uint64(value): NSNumber(value: value)
        case let .number(value): value
        case let .bool(value): value
        case .null: NSNull()
        }
    }
}

private struct DynamicJSONKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// Exact public `/api/sync` wire envelope.
public struct SyncManifest: Decodable, Sendable {
    public let syncVersion: Int
    public let appVersion: String
    public let cursor: String
    public let domains: Domains

    public struct Domains: Decodable, Sendable {
        public let artwork: SyncArtworkDomain?
        public let songs: SyncSongsDomain?
    }

    /// Validate version and every present domain before committing state.
    public func validate(expectedAppVersion: String) throws {
        guard syncVersion == 1, appVersion == expectedAppVersion,
              cursor.hasPrefix("s1.") else {
            throw FestivalAPIError.invalidResponse
        }
        try domains.artwork?.validate()
        try domains.songs?.validate()
    }
}
