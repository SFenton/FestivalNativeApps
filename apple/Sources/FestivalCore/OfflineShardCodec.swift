import CryptoKit
import Foundation
import zlib

// MARK: - Offline codec errors

/// A shard failure never commits bytes or a manifest position.
public enum OfflineCodecError: Error, Equatable, Sendable {
    case invalid, shaMismatch, decompressedTooLarge, invalidGzip
}

/// Decoded, typed FFLS columnar shard. Nullable fields preserve absent wire values.
public struct OfflineShard: Decodable, Sendable {
    public let fmt: String
    public let domain: String
    public let shard: String
    public let pub: Int
    public let dirEpoch: Int?
    public let cols: OfflineColumns
    public let doc: OfflineJSON?
    public let docRawData: Data?
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fmt = try c.decode(String.self, forKey: .fmt)
        domain = try c.decode(String.self, forKey: .domain)
        shard = try c.decode(String.self, forKey: .shard)
        pub = try c.decode(Int.self, forKey: .pub)
        dirEpoch = try c.decodeIfPresent(Int.self, forKey: .dirEpoch)
        cols = try c.decodeIfPresent(OfflineColumns.self, forKey: .cols) ?? .empty
        doc = try c.decodeIfPresent(OfflineJSON.self, forKey: .doc)
        docRawData = nil
    }
    internal init(fmt: String, domain: String, shard: String, pub: Int, dirEpoch: Int?, cols: OfflineColumns, doc: OfflineJSON?, docRawData: Data?) {
        self.fmt = fmt
        self.domain = domain
        self.shard = shard
        self.pub = pub
        self.dirEpoch = dirEpoch
        self.cols = cols
        self.doc = doc
        self.docRawData = docRawData
    }
    /// Verbatim UTF-8 JSON bytes for `doc` when decoded from wire bytes, falling back to `OfflineJSON.data()`.
    public func docData() throws -> Data? {
        if let docRawData { return docRawData }
        return try doc?.data()
    }
    private enum CodingKeys: String, CodingKey { case fmt, domain, shard, pub, dirEpoch, cols, doc }
}

/// Parallel FFLS columns, with nested contiguous ranges.
public struct OfflineColumns: Decodable, Sendable {
    public var key: [String] = [], value: [String] = []
    public var ord: [Int] = [], id: [String] = [], name: [String] = [], fold: [String] = []
    public var type: [Int] = [], teamKey: [String] = [], memberStart: [Int] = [], memberCount: [Int] = []
    public var songId: [String] = [], reportedTotalEntries: [Int] = [], localEntries: [Int] = []
    public var showTotals: [Int] = [], rawMaxScore: [Int?] = [], leewayRemovedAbove: [String?] = [], leewayExact: [String?] = []
    public var rowStart: [Int] = [], rowCount: [Int] = []
    public var scopeKind: [Int] = [], code: [String] = [], metric: [Int] = [], totalRanked: [Int] = []
    public var member: Members = .init(), row: Rows = .init(), stat: Stats = .init()
    public var instrument: [Int] = [], apiOrd: [Int] = [], score: [Int] = [], accuracy: [Int] = [], fl: [Int] = []
    public var season: [Int?] = [], rank: [Int?] = [], totalEntries: [Int?] = [], percentile: [Double?] = []
    public var endTime: [String?] = [], lastPlayedAt: [String?] = [], minLeeway: [Double?] = []
    public var validScores: [String?] = [], isValid: [Int?] = [], validScore: [Int?] = [], validAccuracy: [Int?] = []
    public var validIsFc: [Int?] = [], validStars: [Int?] = [], validRank: [Int?] = []
    public var validTotalEntries: [Int?] = [], validLastPlayedAt: [String?] = []
    static let empty = Self()
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case key, value, ord, id, name, fold, type, teamKey, memberStart, memberCount, songId
        case reportedTotalEntries, localEntries, showTotals, rawMaxScore, leewayRemovedAbove, leewayExact
        case rowStart, rowCount, scopeKind, code, metric, totalRanked, member, row, stat
        case instrument, apiOrd, score, accuracy, fl, season, rank, totalEntries, percentile, endTime
        case lastPlayedAt, minLeeway, validScores, isValid, validScore, validAccuracy, validIsFc
        case validStars, validRank, validTotalEntries, validLastPlayedAt
    }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func array<T: Decodable>(_ key: CodingKeys) throws -> [T] { try c.decodeIfPresent([T].self, forKey: key) ?? [] }
        key = try array(.key); value = try array(.value); ord = try array(.ord); id = try array(.id)
        name = try array(.name); fold = try array(.fold); type = try array(.type); teamKey = try array(.teamKey)
        memberStart = try array(.memberStart); memberCount = try array(.memberCount)
        songId = try array(.songId); reportedTotalEntries = try array(.reportedTotalEntries)
        localEntries = try array(.localEntries); showTotals = try array(.showTotals)
        rawMaxScore = try array(.rawMaxScore); leewayRemovedAbove = try array(.leewayRemovedAbove)
        leewayExact = try array(.leewayExact); rowStart = try array(.rowStart); rowCount = try array(.rowCount)
        scopeKind = try array(.scopeKind); code = try array(.code); metric = try array(.metric)
        totalRanked = try array(.totalRanked)
        member = try c.decodeIfPresent(Members.self, forKey: .member) ?? .init()
        row = try c.decodeIfPresent(Rows.self, forKey: .row) ?? .init()
        stat = try c.decodeIfPresent(Stats.self, forKey: .stat) ?? .init()
        instrument = try array(.instrument); apiOrd = try array(.apiOrd); score = try array(.score)
        accuracy = try array(.accuracy); fl = try array(.fl); season = try array(.season)
        rank = try array(.rank); totalEntries = try array(.totalEntries); percentile = try array(.percentile)
        endTime = try array(.endTime); lastPlayedAt = try array(.lastPlayedAt); minLeeway = try array(.minLeeway)
        validScores = try array(.validScores); isValid = try array(.isValid); validScore = try array(.validScore)
        validAccuracy = try array(.validAccuracy); validIsFc = try array(.validIsFc); validStars = try array(.validStars)
        validRank = try array(.validRank); validTotalEntries = try array(.validTotalEntries)
        validLastPlayedAt = try array(.validLastPlayedAt)
    }
    public struct Members: Decodable, Sendable {
        public var slot: [Int] = [], account: [Int] = [], instrument: [Int] = [], score: [Int] = []
        public var accuracy: [Int] = [], fl: [Int] = [], season: [Int?] = []
        public init() {}
        private enum CodingKeys: String, CodingKey { case slot, account, instrument, score, accuracy, fl, season }
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            slot = try c.decodeIfPresent([Int].self, forKey: .slot) ?? []
            account = try c.decodeIfPresent([Int].self, forKey: .account) ?? []
            instrument = try c.decodeIfPresent([Int].self, forKey: .instrument) ?? []
            score = try c.decodeIfPresent([Int].self, forKey: .score) ?? []
            accuracy = try c.decodeIfPresent([Int].self, forKey: .accuracy) ?? []
            fl = try c.decodeIfPresent([Int].self, forKey: .fl) ?? []
            season = try c.decodeIfPresent([Int?].self, forKey: .season) ?? []
        }
    }
    public struct Rows: Decodable, Sendable {
        public var account: [Int] = [], band: [Int] = [], rank: [Int] = [], apiRank: [Int?] = []
        public var score: [Int] = [], accuracy: [Int] = [], fl: [Int] = [], season: [Int?] = []
        public var pct: [Int?] = [], memberStart: [Int] = [], memberCount: [Int] = []
        public init() {}
        private enum CodingKeys: String, CodingKey {
            case account, band, rank, apiRank, score, accuracy, fl, season, pct, memberStart, memberCount
        }
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            account = try c.decodeIfPresent([Int].self, forKey: .account) ?? []
            band = try c.decodeIfPresent([Int].self, forKey: .band) ?? []
            rank = try c.decodeIfPresent([Int].self, forKey: .rank) ?? []
            apiRank = try c.decodeIfPresent([Int?].self, forKey: .apiRank) ?? []
            score = try c.decodeIfPresent([Int].self, forKey: .score) ?? []
            accuracy = try c.decodeIfPresent([Int].self, forKey: .accuracy) ?? []
            fl = try c.decodeIfPresent([Int].self, forKey: .fl) ?? []
            season = try c.decodeIfPresent([Int?].self, forKey: .season) ?? []
            pct = try c.decodeIfPresent([Int?].self, forKey: .pct) ?? []
            memberStart = try c.decodeIfPresent([Int].self, forKey: .memberStart) ?? []
            memberCount = try c.decodeIfPresent([Int].self, forKey: .memberCount) ?? []
        }
    }
    public struct Stats: Decodable, Sendable {
        public var subject: [Int] = [], rank: [Int] = [], score: [Int64?] = [], pct: [Int?] = []
        public var fc: [Int?] = [], played: [Int?] = [], payload: [String?] = []
        public init() {}
        private enum CodingKeys: String, CodingKey { case subject, rank, score, pct, fc, played, payload }
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            subject = try c.decodeIfPresent([Int].self, forKey: .subject) ?? []
            rank = try c.decodeIfPresent([Int].self, forKey: .rank) ?? []
            score = try c.decodeIfPresent([Int64?].self, forKey: .score) ?? []
            pct = try c.decodeIfPresent([Int?].self, forKey: .pct) ?? []
            fc = try c.decodeIfPresent([Int?].self, forKey: .fc) ?? []
            played = try c.decodeIfPresent([Int?].self, forKey: .played) ?? []
            payload = try c.decodeIfPresent([String?].self, forKey: .payload) ?? []
        }
    }
}

/// A lossless subject document, encoded without expanding service endpoint models.
public indirect enum OfflineJSON: Codable, Sendable, Equatable {
    case object([String: OfflineJSON]), array([OfflineJSON]), string(String), integer(Int64), unsignedInteger(UInt64), decimal(Decimal), number(Double), bool(Bool), null
    public init(from decoder: any Decoder) throws {
        if let c = try? decoder.container(keyedBy: Key.self) {
            self = .object(try c.allKeys.reduce(into: [:]) { $0[$1.stringValue] = try c.decode(Self.self, forKey: $1) })
        } else if var c = try? decoder.unkeyedContainer() {
            var values: [Self] = []
            while !c.isAtEnd { values.append(try c.decode(Self.self)) }
            self = .array(values)
        } else {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .null }
            else if let v = try? c.decode(Bool.self) { self = .bool(v) }
            else if let v = try? c.decode(Int64.self) { self = .integer(v) }
            else if let v = try? c.decode(UInt64.self) { self = .unsignedInteger(v) }
            else if let v = try? c.decode(String.self) { self = .string(v) }
            else if let v = try? c.decode(Decimal.self) { self = .decimal(v) }
            else { self = .number(try c.decode(Double.self)) }
        }
    }
    public func encode(to encoder: any Encoder) throws {
        switch self {
        case let .object(value):
            var c = encoder.container(keyedBy: Key.self)
            for (k, v) in value { if let key = Key(stringValue: k) { try c.encode(v, forKey: key) } }
        case let .array(value): var c = encoder.unkeyedContainer(); try c.encode(contentsOf: value)
        case let .string(value): var c = encoder.singleValueContainer(); try c.encode(value)
        case let .integer(value): var c = encoder.singleValueContainer(); try c.encode(value)
        case let .unsignedInteger(value): var c = encoder.singleValueContainer(); try c.encode(value)
        case let .decimal(value): var c = encoder.singleValueContainer(); try c.encode(value)
        case let .number(value): var c = encoder.singleValueContainer(); try c.encode(value)
        case let .bool(value): var c = encoder.singleValueContainer(); try c.encode(value)
        case .null: var c = encoder.singleValueContainer(); try c.encodeNil()
        }
    }
    public func data() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

/// Wire verification precedes inflate; column ranges and flags precede SQLite.
public enum OfflineShardCodec {
    public static func verifyWire(_ data: Data, sha256: String, wireBytes: Int) throws {
        guard !data.isEmpty, data.count <= 4_194_304, data.count == wireBytes,
              SyncArtworkItem.isValidSHA256(sha256) else { throw OfflineCodecError.invalid }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw OfflineCodecError.shaMismatch }
    }
    public static func gunzip(_ data: Data, rawBytes: Int) throws -> Data {
        guard rawBytes >= 0 else { throw OfflineCodecError.invalid }
        guard rawBytes <= 16_777_216 else { throw OfflineCodecError.decompressedTooLarge }
        let cap = rawBytes + 1
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw OfflineCodecError.invalidGzip
        }
        defer { inflateEnd(&stream) }
        var output = Data()
        return try data.withUnsafeBytes { pointer in
            guard let base = pointer.baseAddress else { throw OfflineCodecError.invalid }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base.assumingMemoryBound(to: Bytef.self))
            stream.avail_in = uInt(data.count)
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                let count = min(buffer.count, cap - output.count)
                guard count > 0 else { throw OfflineCodecError.decompressedTooLarge }
                let result = buffer.withUnsafeMutableBytes { bytes -> Int32 in
                    stream.next_out = bytes.baseAddress?.assumingMemoryBound(to: Bytef.self)
                    stream.avail_out = uInt(count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                output.append(contentsOf: buffer.prefix(count - Int(stream.avail_out)))
                if output.count >= cap { throw OfflineCodecError.decompressedTooLarge }
                if result == Z_STREAM_END {
                    guard output.count == rawBytes, stream.avail_in == 0 else { throw OfflineCodecError.invalidGzip }
                    return output
                }
                guard result == Z_OK || result == Z_BUF_ERROR, stream.avail_in > 0 || stream.avail_out == 0 else {
                    throw OfflineCodecError.invalidGzip
                }
            }
        }
    }
    /// Decode and validate typed columns and FFLS enum ranges.
    public static func decode(_ data: Data, ref: OfflineShardRef, domain: String, dirEpoch: Int?) throws -> OfflineShard {
        let shard = try JSONDecoder().decode(OfflineShard.self, from: data)
        guard shard.fmt == "fstc/1", shard.domain == domain, shard.shard == ref.shardKey,
              shard.pub > 0, shard.dirEpoch == dirEpoch else { throw OfflineCodecError.invalid }
        let c = shard.cols
        func equal(_ values: [Int]) throws { guard Set(values).count <= 1 else { throw OfflineCodecError.invalid } }
        func range(_ starts: [Int], _ counts: [Int], _ child: Int) throws {
            try equal([starts.count, counts.count])
            var cursor = 0
            for i in starts.indices {
                guard starts[i] == cursor, counts[i] >= 0, counts[i] <= child - cursor else {
                    throw OfflineCodecError.invalid
                }
                cursor += counts[i]
            }
            guard cursor == child else { throw OfflineCodecError.invalid }
        }
        if domain == "offline-subjects" {
            if ref.shardKey == "p.scores" {
                var sizes = [c.songId.count, c.instrument.count, c.apiOrd.count, c.score.count, c.accuracy.count]
                sizes += [c.fl.count, c.season.count, c.rank.count, c.totalEntries.count, c.percentile.count]
                sizes += [c.endTime.count, c.lastPlayedAt.count, c.minLeeway.count, c.validScores.count]
                sizes += [c.isValid.count, c.validScore.count, c.validAccuracy.count, c.validIsFc.count]
                sizes += [c.validStars.count, c.validRank.count, c.validTotalEntries.count, c.validLastPlayedAt.count]
                let validAccuracy = c.validAccuracy.allSatisfy { value in guard let value else { return true }; return value == -1 || (0...1_000_000).contains(value) }
                guard sizes.allSatisfy({ $0 == ref.rows }), c.instrument.allSatisfy({ (0...8).contains($0) }),
                      c.accuracy.allSatisfy({ $0 == -1 || (0...1_000_000).contains($0) }), validAccuracy else { throw OfflineCodecError.invalid }
            } else if ref.rows != 1 || shard.doc == nil { throw OfflineCodecError.invalid }
        } else if domain == "offline-meta" {
            try equal([c.key.count, c.value.count])
            guard c.key.count == ref.rows, Set(c.key).count == c.key.count,
                  c.key.allSatisfy(Self.validMetaKey) else { throw OfflineCodecError.invalid }
        } else if domain == "offline-dir" {
            if ref.shardKey.hasPrefix("acct:") {
                try equal([c.ord.count, c.id.count, c.name.count, c.fold.count])
                guard c.ord.count == ref.rows, c.id.allSatisfy({ $0.isEmpty || ($0.utf8.count == 32 && $0.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }) }) else { throw OfflineCodecError.invalid }
            } else {
                try equal([c.ord.count, c.id.count, c.type.count, c.teamKey.count, c.name.count, c.fold.count, c.memberStart.count, c.memberCount.count])
                try range(c.memberStart, c.memberCount, c.member.slot.count)
                try equal([c.member.slot.count, c.member.account.count])
                guard c.ord.count == ref.rows, c.type.allSatisfy({ (0...2).contains($0) }),
                      c.id.allSatisfy({ $0 == UUID(uuidString: $0)?.uuidString.lowercased() }) else { throw OfflineCodecError.invalid }
            }
        } else if domain == "offline-boards" || domain == "offline-bandboards" {
            let sizes = [c.songId.count, c.reportedTotalEntries.count, c.localEntries.count, c.showTotals.count, c.rowStart.count, c.rowCount.count]
            try equal(sizes); try range(c.rowStart, c.rowCount, c.row.rank.count)
            if domain == "offline-boards" {
                try equal([c.songId.count, c.rawMaxScore.count, c.leewayRemovedAbove.count, c.leewayExact.count])
                try equal([c.row.account.count, c.row.rank.count, c.row.apiRank.count, c.row.score.count, c.row.accuracy.count, c.row.fl.count, c.row.season.count, c.row.pct.count])
            } else {
                try equal([c.row.band.count, c.row.rank.count, c.row.score.count, c.row.accuracy.count, c.row.fl.count, c.row.season.count, c.row.pct.count, c.row.memberStart.count, c.row.memberCount.count])
                try range(c.row.memberStart, c.row.memberCount, c.member.slot.count)
                try equal([c.member.slot.count, c.member.account.count, c.member.instrument.count, c.member.score.count, c.member.accuracy.count, c.member.fl.count, c.member.season.count])
                guard c.member.instrument.allSatisfy({ $0 == -1 || (0...8).contains($0) }),
                      c.member.score.allSatisfy({ $0 >= -1 }), c.member.accuracy.allSatisfy({ $0 == -1 || (0...1_000_000).contains($0) }),
                      c.member.fl.allSatisfy({ (0...255).contains($0) }) else { throw OfflineCodecError.invalid }
            }
            guard c.row.rank.count == ref.rows, c.showTotals.allSatisfy({ (0...1).contains($0) }),
                  c.row.fl.allSatisfy({ (0...255).contains($0) }) else { throw OfflineCodecError.invalid }
            for value in c.leewayRemovedAbove.compactMap({ $0 }) { _ = try OfflineLeewayCodec.offsets(value) }
            for value in c.leewayExact.compactMap({ $0 }) { _ = try OfflineLeewayCodec.exact(value) }
        } else if domain == "offline-rankings" || domain == "offline-profiles" {
            try equal([c.scopeKind.count, c.code.count, c.metric.count, c.totalRanked.count, c.rowStart.count, c.rowCount.count])
            try range(c.rowStart, c.rowCount, c.stat.subject.count)
            try equal([c.stat.subject.count, c.stat.rank.count, c.stat.score.count, c.stat.pct.count, c.stat.fc.count, c.stat.played.count, c.stat.payload.count])
            guard c.stat.subject.count == ref.rows, c.scopeKind.allSatisfy({ (0...1).contains($0) }) else { throw OfflineCodecError.invalid }
        } else { throw OfflineCodecError.invalid }
        if domain == "offline-subjects", ref.shardKey == "p.scores" {
            guard c.fl.allSatisfy({ (0...255).contains($0) }) else { throw OfflineCodecError.invalid }
        }
        if shard.doc != nil, let rawDoc = Self.extractTopLevelJSONValue(named: "doc", from: data) {
            return OfflineShard(fmt: shard.fmt, domain: shard.domain, shard: shard.shard, pub: shard.pub, dirEpoch: shard.dirEpoch, cols: shard.cols, doc: shard.doc, docRawData: rawDoc)
        }
        return shard
    }
    private static func extractTopLevelJSONValue(named target: String, from data: Data) -> Data? {
        let bytes = Array(data)
        let n = bytes.count
        var i = 0
        func skipWS() {
            while i < n {
                let b = bytes[i]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { i += 1 } else { break }
            }
        }
        func skipString() -> Range<Int>? {
            guard i < n, bytes[i] == 0x22 else { return nil }
            let start = i
            i += 1
            while i < n {
                let b = bytes[i]
                if b == 0x5C {
                    i += 2
                } else if b == 0x22 {
                    i += 1
                    return start..<i
                } else {
                    i += 1
                }
            }
            return nil
        }
        func skipValue() -> Range<Int>? {
            skipWS()
            guard i < n else { return nil }
            let start = i
            let first = bytes[i]
            if first == 0x22 { return skipString() }
            if first == 0x7B || first == 0x5B {
                var depth = 0
                while i < n {
                    let b = bytes[i]
                    if b == 0x22 {
                        guard skipString() != nil else { return nil }
                    } else if b == 0x7B || b == 0x5B {
                        depth += 1
                        i += 1
                    } else if b == 0x7D || b == 0x5D {
                        depth -= 1
                        i += 1
                        if depth == 0 { return start..<i }
                    } else {
                        i += 1
                    }
                }
                return nil
            }
            while i < n {
                let b = bytes[i]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x2C || b == 0x7D || b == 0x5D { break }
                i += 1
            }
            return start..<i
        }
        skipWS()
        guard i < n, bytes[i] == 0x7B else { return nil }
        i += 1
        var matched: Range<Int>?
        while true {
            skipWS()
            guard i < n else { return nil }
            if bytes[i] == 0x7D { break }
            guard let keyRange = skipString() else { return nil }
            let inner = bytes[(keyRange.lowerBound + 1)..<(keyRange.upperBound - 1)]
            let key: String?
            if inner.contains(0x5C) {
                key = try? JSONDecoder().decode(String.self, from: Data(bytes[keyRange]))
            } else {
                key = String(decoding: inner, as: UTF8.self)
            }
            skipWS()
            guard i < n, bytes[i] == 0x3A else { return nil }
            i += 1
            guard let valueRange = skipValue() else { return nil }
            if key == target { matched = valueRange }
            skipWS()
            guard i < n else { return nil }
            if bytes[i] == 0x2C { i += 1; continue }
            if bytes[i] == 0x7D { break }
            return nil
        }
        return matched.map { Data(bytes[$0]) }
    }
    public static func validMetaKey(_ key: String) -> Bool {
        guard !key.hasPrefix("subject_status:"), !key.hasPrefix("offline-meta:"), !key.hasPrefix("local:") else { return false }
        let b = Array(key.utf8)
        return (1...64).contains(b.count) && (97...122).contains(b[0]) &&
            b.dropFirst().allSatisfy { (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 46 || $0 == 45 }
    }
}
