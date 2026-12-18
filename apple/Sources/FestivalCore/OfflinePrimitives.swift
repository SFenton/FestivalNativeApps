import Foundation

// MARK: - Offline wire primitives

/// Stable FFLS FNV-1a hash for the eight song buckets.
public enum OfflineFNV1a32 {
    public static func hash(_ value: String) -> UInt32 {
        value.utf8.reduce(UInt32(0x811c9dc5)) { ($0 ^ UInt32($1)) &* 0x01000193 }
    }
    public static func shardBucket(songId: String) -> Int { Int(hash(songId) % 8) }
}

/// Service directory folding, with ASCII whitespace only.
public enum OfflineNameFold {
    public static func fold(_ value: String) -> String {
        let stripped = value.decomposedStringWithCompatibilityMapping.unicodeScalars.filter {
            ![Unicode.GeneralCategory.nonspacingMark, .spacingMark, .enclosingMark].contains($0.properties.generalCategory)
        }
        return String(String.UnicodeScalarView(stripped)).lowercased().split(whereSeparator: {
            $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\u{0B}" || $0 == "\u{0C}"
        }).joined(separator: " ")
    }
}

/// RFC 4122 big-endian UUID bytes, with an explicitly separate band subject key.
public enum OfflineUUIDCodec {
    public static func data(_ value: UUID) -> Data {
        Data([value.uuid.0, value.uuid.1, value.uuid.2, value.uuid.3, value.uuid.4, value.uuid.5,
              value.uuid.6, value.uuid.7, value.uuid.8, value.uuid.9, value.uuid.10, value.uuid.11,
              value.uuid.12, value.uuid.13, value.uuid.14, value.uuid.15])
    }
    public static func uuid(_ data: Data) -> UUID? {
        guard data.count == 16 else { return nil }
        let b = Array(data)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
    public static func subject(_ value: UUID) -> String { "b:" + value.uuidString.lowercased() }
}

extension Instrument {
    /// The FFLS chart ordinal, not the service instrument bitmask.
    public var offlineCode: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

extension BandType {
    /// The FFLS band-type ordinal.
    public var offlineCode: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// Lossless flag decoding, retaining unknowns for model conversion.
public struct OfflineScoreFlags: Equatable, Sendable {
    public let fl: UInt8
    public init(fl: UInt8) { self.fl = fl }
    public static func validated(_ value: Int) throws -> Self {
        guard (0...255).contains(value) else { throw OfflineCodecError.invalid }
        return .init(fl: UInt8(value))
    }
    public var isFullCombo: Bool? { (fl & 2) != 0 ? (fl & 1) != 0 : nil }
    public var stars: Int? { let value = Int((fl >> 2) & 7); return value == 7 ? nil : value }
    public var difficulty: Int { Int((fl >> 5) & 7) - 1 }
}

/// The 101 threshold deltas and 13-byte exact bitset.
public enum OfflineLeewayCodec {
    public static func offsets(_ encoded: String) throws -> [Int] {
        guard let data = Data(base64Encoded: encoded) else { throw OfflineCodecError.invalid }
        let bytes = Array(data)
        var index = 0
        var values: [Int] = []
        var prefix = 0
        for _ in 0..<101 {
            var value = 0, shift = 0
            var byte: UInt8
            repeat {
                guard index < bytes.count, shift < 63 else { throw OfflineCodecError.invalid }
                byte = bytes[index]; index += 1
                value |= Int(byte & 0x7f) << shift; shift += 7
            } while byte & 0x80 != 0
            let delta = (value & 1) == 0 ? value >> 1 : -((value >> 1) + 1)
            let (sum, overflow) = prefix.addingReportingOverflow(delta)
            guard !overflow, sum >= 0 else { throw OfflineCodecError.invalid }
            prefix = sum; values.append(prefix)
        }
        guard index == bytes.count else { throw OfflineCodecError.invalid }
        return values
    }
    public static func leewayTenths(_ leeway: Double) -> Int {
        min(50, max(-50, Int((leeway * 10.0).rounded(.toNearestOrAwayFromZero))))
    }
    public static func threshold(rawMaxScore: Int, leewayTenths: Int) -> Int {
        Int(Double(rawMaxScore) * (1.0 + Double(leewayTenths) / 1000.0))
    }
    public static func threshold(rawMaxScore: Int, leeway: Double) -> Int {
        Int(Double(rawMaxScore) * (1.0 + leeway / 100.0))
    }
    public static func exact(_ encoded: String) throws -> Data {
        guard let data = Data(base64Encoded: encoded), data.count == 13,
              data[12] & 0xe0 == 0 else { throw OfflineCodecError.invalid }
        return data
    }
    public static func bit(_ data: Data, _ index: Int) -> Bool {
        guard (0..<101).contains(index) else { return false }
        return data[index / 8] & (1 << (index % 8)) != 0
    }
}
